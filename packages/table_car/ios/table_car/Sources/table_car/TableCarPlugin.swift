import CarPlay
import Flutter
import UIKit

/// Opis ekranu samochodu (kursy albo kolejka). Aplikacja podaje go kanałem „pl.table.car”, a scena samochodu
/// go rysuje. Zapisany w UserDefaults, żeby CarPlay miał go od razu po podłączeniu telefonu.
final class CarState {
  static let shared = CarState()

  private static let key = "table_car_state"

  private(set) var state: [String: Any] = [:]
  var onChange: (() -> Void)?
  var connectionSink: FlutterEventSink?
  var connected = false {
    didSet { connectionSink?(connected ? "carplay" : "none") }
  }

  /// Ten sam stan (telefon odświeża kursy co pół minuty) nie rusza ekranu samochodu.
  func update(_ value: [String: Any]) {
    load()
    guard !NSDictionary(dictionary: state).isEqual(to: value) else { return }
    state = value
    if let data = try? JSONSerialization.data(withJSONObject: value) {
      UserDefaults.standard.set(data, forKey: CarState.key)
    }
    onChange?()
  }

  func load() {
    guard state.isEmpty,
      let data = UserDefaults.standard.data(forKey: CarState.key),
      let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return }
    state = value
  }
}

public class TableCarPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = TableCarPlugin()
    let channel = FlutterMethodChannel(name: "pl.table.car", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(instance, channel: channel)
    let events = FlutterEventChannel(name: "pl.table.car/connection", binaryMessenger: registrar.messenger())
    events.setStreamHandler(instance)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "ping":
      result(nil)
    case "show":
      CarState.shared.update(call.arguments as? [String: Any] ?? [:])
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    CarState.shared.connectionSink = events
    events(CarState.shared.connected ? "carplay" : "none")
    return nil
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    CarState.shared.connectionSink = nil
    return nil
  }
}

/// Wiersz ekranu (`CarRow` w `table_car.dart`): tytuł, stan w kolorze i zwykłe linie.
private struct CarRow {
  let icon: String
  let tone: String
  let title: String
  let details: [String]

  init(_ json: [String: Any]) {
    icon = json["icon"] as? String ?? ""
    tone = json["tone"] as? String ?? ""
    title = json["title"] as? String ?? ""
    let status = json["status"] as? String
    details = ([status].compactMap { $0 } + (json["lines"] as? [String] ?? [])).filter { !$0.isEmpty }
  }

  init(icon: String, title: String, detail: String) {
    self.icon = icon
    tone = "accent"
    self.title = title
    details = [detail]
  }

  var item: CPInformationItem {
    CPInformationItem(title: title, detail: details.joined(separator: " · "))
  }
}

/// Jedna dostawa (`CarStop` w `table_car.dart`).
private struct CarStop {
  let id: String
  let address: String
  let phone: String
  let rows: [CarRow]
  let summary: CarRow

  init(_ json: [String: Any]) {
    id = json["id"] as? String ?? ""
    address = json["address"] as? String ?? ""
    phone = json["phone"] as? String ?? ""
    rows = (json["rows"] as? [[String: Any]] ?? []).map { CarRow($0) }
    summary = CarRow(json["summary"] as? [String: Any] ?? [:])
  }
}

/// Scena CarPlay (Info.plist: CPTemplateApplicationSceneSessionRoleApplication → TableCarSceneDelegate).
///
/// Te same ekrany co w Android Auto: najbliższa dostawa z przyciskami „Nawiguj” (Mapy w aucie) i „Zadzwoń”, przy kilku
/// „Wszystkie (3)” z listą, a bez dostaw kolejka albo powrót do lokalu. Nowy stan zmienia treść otwartych ekranów
/// w miejscu, więc nie wyrzuca kierowcy z listy.
@objc(TableCarSceneDelegate)
public class TableCarSceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private var interfaceController: CPInterfaceController?
  private weak var scene: CPTemplateApplicationScene?

  private var home: CPInformationTemplate?
  private var list: CPListTemplate?
  private var detail: (id: String, template: CPInformationTemplate)?

  private var stops: [CarStop] {
    (CarState.shared.state["stops"] as? [[String: Any]] ?? []).map { CarStop($0) }
  }

  public func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didConnect interfaceController: CPInterfaceController
  ) {
    self.interfaceController = interfaceController
    scene = templateApplicationScene
    CarState.shared.load()
    CarState.shared.connected = true
    CarState.shared.onChange = { [weak self] in
      DispatchQueue.main.async { self?.render() }
    }
    render()
  }

  public func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnectInterfaceController interfaceController: CPInterfaceController
  ) {
    self.interfaceController = nil
    home = nil
    list = nil
    detail = nil
    CarState.shared.connected = false
    CarState.shared.onChange = nil
  }

  // MARK: Ekrany

  private func render() {
    let stops = self.stops
    renderHome(stops)
    renderList(stops)
    renderDetail(stops)
  }

  private func renderHome(_ stops: [CarStop]) {
    let template: CPInformationTemplate
    if let home = home {
      template = home
    } else {
      template = CPInformationTemplate(title: "Dostawy", layout: .leading, items: [], actions: [])
    }

    if let stop = stops.first {
      template.items = stop.rows.map(\.item)
      template.actions = actions(for: stop)
    } else {
      let state = CarState.shared.state
      var rows = (state["rows"] as? [[String: Any]] ?? []).map { CarRow($0) }
      if rows.isEmpty {
        rows = [
          CarRow(
            icon: "shift",
            title: "Zacznij zmianę w telefonie",
            detail: "Otwórz Table for employees i zeskanuj kod w lokalu."
          )
        ]
      }
      template.items = rows.map(\.item)
      if let address = state["returnTo"] as? String, !address.isEmpty {
        template.actions = [navigateButton("Nawiguj do lokalu", address: address)]
      } else {
        template.actions = []
      }
    }

    if stops.count > 1 {
      template.trailingNavigationBarButtons = [
        CPBarButton(title: "Wszystkie (\(stops.count))") { [weak self] _ in self?.showList() }
      ]
    } else {
      template.trailingNavigationBarButtons = []
    }

    if home == nil {
      home = template
      interfaceController?.setRootTemplate(template, animated: false, completion: nil)
    }
  }

  private func renderList(_ stops: [CarStop]) {
    guard let list = list, isOpen(list) else { return }
    if stops.count < 2 {
      // Została jedna dostawa: wystarczy pierwszy ekran.
      self.list = nil
      detail = nil
      interfaceController?.popToRootTemplate(animated: true, completion: nil)
    } else {
      list.updateSections([section(stops)])
    }
  }

  private func renderDetail(_ stops: [CarStop]) {
    guard let detail = detail, isOpen(detail.template) else { return }
    if let stop = stops.first(where: { $0.id == detail.id }) {
      detail.template.items = stop.rows.map(\.item)
      detail.template.actions = actions(for: stop)
    } else {
      // Dostarczona albo oddana: wraca do listy.
      self.detail = nil
      interfaceController?.popTemplate(animated: true, completion: nil)
    }
  }

  private func isOpen(_ template: CPTemplate) -> Bool {
    interfaceController?.templates.contains { $0 === template } ?? false
  }

  private func showList() {
    let template = CPListTemplate(title: "Wszystkie dostawy", sections: [section(stops)])
    list = template
    interfaceController?.pushTemplate(template, animated: true, completion: nil)
  }

  private func show(_ stop: CarStop) {
    let template = CPInformationTemplate(
      title: "Dostawa",
      layout: .leading,
      items: stop.rows.map(\.item),
      actions: actions(for: stop)
    )
    detail = (id: stop.id, template: template)
    interfaceController?.pushTemplate(template, animated: true, completion: nil)
  }

  private func section(_ stops: [CarStop]) -> CPListSection {
    let items = stops.prefix(CPListTemplate.maximumItemCount).map { stop -> CPListItem in
      let item = CPListItem(
        text: stop.summary.title,
        detailText: stop.summary.details.joined(separator: " · "),
        image: image(for: stop.summary),
        accessoryImage: nil,
        accessoryType: .disclosureIndicator
      )
      item.handler = { [weak self] _, completion in
        self?.show(stop)
        completion()
      }
      return item
    }
    return CPListSection(items: Array(items))
  }

  // MARK: Przyciski

  /// Etap kursu zmienia się tylko na telefonie, nie w czasie jazdy.
  private func actions(for stop: CarStop) -> [CPTextButton] {
    var buttons: [CPTextButton] = []
    if !stop.address.isEmpty {
      buttons.append(navigateButton("Nawiguj", address: stop.address))
    }
    if !stop.phone.isEmpty {
      let number = stop.phone.replacingOccurrences(of: " ", with: "")
      buttons.append(
        CPTextButton(title: "Zadzwoń", textStyle: .normal) { [weak self] _ in
          self?.open(URL(string: "tel:\(number)"))
        }
      )
    }
    return buttons
  }

  private func navigateButton(_ title: String, address: String) -> CPTextButton {
    CPTextButton(title: title, textStyle: .confirm) { [weak self] _ in
      self?.open(self?.mapsURL(address))
    }
  }

  private func mapsURL(_ address: String) -> URL? {
    var components = URLComponents()
    components.scheme = "maps"
    components.host = ""
    components.queryItems = [URLQueryItem(name: "daddr", value: address), URLQueryItem(name: "dirflg", value: "d")]
    return components.url
  }

  private func open(_ url: URL?) {
    guard let url = url, let scene = scene else { return }
    scene.open(url, options: nil, completionHandler: nil)
  }

  // MARK: Ikony listy

  /// Ikona etapu w kolorze aplikacji: do jasnego albo ciemnego ekranu samochodu.
  private func image(for row: CarRow) -> UIImage? {
    // Pierwszy symbol, który zna ten iOS.
    let names: [String]
    switch row.icon {
    case "cooking": names = ["frying.pan.fill", "flame.fill"]
    case "pickup": names = ["bag.fill"]
    default: names = ["scooter", "car.fill"]
    }
    let dark = interfaceController?.carTraitCollection.userInterfaceStyle != .light
    let color: UIColor
    switch row.tone {
    case "pending": color = dark ? UIColor(rgb: 0xFFB547) : UIColor(rgb: 0x9A5B00)
    case "info": color = dark ? UIColor(rgb: 0x60A5FA) : UIColor(rgb: 0x1D4ED8)
    default: color = dark ? UIColor(rgb: 0x00F8B9) : UIColor(rgb: 0x007A5C)
    }
    let size = UIImage.SymbolConfiguration(pointSize: CPListItem.maximumImageSize.height * 0.6, weight: .medium)
    return names.lazy
      .compactMap { UIImage(systemName: $0, withConfiguration: size) }
      .first?
      .withTintColor(color, renderingMode: .alwaysOriginal)
  }
}

private extension UIColor {
  convenience init(rgb: UInt32) {
    self.init(
      red: CGFloat((rgb >> 16) & 0xFF) / 255,
      green: CGFloat((rgb >> 8) & 0xFF) / 255,
      blue: CGFloat(rgb & 0xFF) / 255,
      alpha: 1
    )
  }
}
