import Flutter
import UIKit

/// Natywne szklane przyciski (Liquid Glass, iOS 26) w oknie aplikacji, NAD widokiem Fluttera, i systemowy wybór
/// godziny Apple (`pickTime`, 13.12.2026) w systemowym oknie od dołu.
///
/// To nie są widoki platformy Fluttera (UiKitView): Flutter o nich nie wie, nie składa ich z treścią i nie
/// przechwytuje dotyku. Natywny widok platformy w oknie od dołu blokował na iPhonie całe okno (9.11.2026, kilka
/// razy), a tu przycisk to zwykły UIButton w UIWindow obok widoku Fluttera: dotyk w jego polu trafia do niego,
/// reszta ekranu do Fluttera jak zawsze. Położenie (w punktach widoku Fluttera) podaje strona Dart po każdej
/// klatce, w której miejsce przycisku się ruszyło (`move`), więc przycisk jedzie razem z oknem.
public class TableGlassPlugin: NSObject, FlutterPlugin {
  private var channel: FlutterMethodChannel?
  private var buttons: [Int: UIButton] = [:]
  private weak var flutterView: UIView?
  private var timePicker: TimePickerSession?

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = TableGlassPlugin()
    let channel = FlutterMethodChannel(name: "pl.table.glass", binaryMessenger: registrar.messenger())
    instance.channel = channel
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "show":
      result(show(args))
    case "move":
      if let id = args["id"] as? Int, let button = buttons[id] {
        place(button, args)
      }
      result(nil)
    case "hide":
      if let id = args["id"] as? Int, let button = buttons[id] {
        hide(button)
      }
      result(nil)
    case "remove":
      if let id = args["id"] as? Int {
        buttons.removeValue(forKey: id)?.removeFromSuperview()
      }
      result(nil)
    case "reset":
      // Po ponownym uruchomieniu Darta (hot restart) zostają przyciski z poprzedniego uruchomienia.
      for button in buttons.values {
        button.removeFromSuperview()
      }
      buttons.removeAll()
      timePicker?.close(nil)
      result(nil)
    case "pickTime":
      pickTime(args, result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Pokazuje przycisk w podanym miejscu. False: nie da się (starszy iOS albo brak widoku Fluttera w oknie),
  /// wtedy Flutter zostaje przy swoim szkle.
  private func show(_ args: [String: Any]) -> Bool {
    guard #available(iOS 26.0, *) else { return false }
    guard let id = args["id"] as? Int,
      let view = findFlutterView(),
      let window = view.window
    else { return false }
    let button = buttons[id] ?? makeButton(id)
    configure(button, args)
    if button.superview !== window {
      window.addSubview(button)
    }
    window.bringSubviewToFront(button)
    place(button, args)
    button.layer.removeAllAnimations()
    button.alpha = 1
    button.isUserInteractionEnabled = true
    return true
  }

  /// Ustawia przycisk w miejscu z Darta (punkty widoku Fluttera), bez animacji: jedzie razem z oknem.
  private func place(_ button: UIButton, _ args: [String: Any]) {
    guard let view = findFlutterView(), let window = button.superview else { return }
    let rect = CGRect(
      x: args["x"] as? Double ?? 0,
      y: args["y"] as? Double ?? 0,
      width: args["width"] as? Double ?? 44,
      height: args["height"] as? Double ?? 44)
    UIView.performWithoutAnimation {
      button.frame = view.convert(rect, to: window)
    }
  }

  private func hide(_ button: UIButton) {
    button.layer.removeAllAnimations()
    button.alpha = 0
    button.isUserInteractionEnabled = false
  }

  private func makeButton(_ id: Int) -> UIButton {
    let button = UIButton(type: .system)
    button.alpha = 0
    // Czytnik ekranu dostaje przycisk od Fluttera (ten sam napis i działanie), bez drugiego natywnego.
    button.isAccessibilityElement = false
    button.accessibilityElementsHidden = true
    button.tag = id
    button.addTarget(self, action: #selector(pressed(_:)), for: .touchUpInside)
    buttons[id] = button
    return button
  }

  @objc private func pressed(_ button: UIButton) {
    // Przycisk zostaje: zjeżdża razem z oknem, a znika, gdy okno się zamknie (`remove`).
    channel?.invokeMethod("pressed", arguments: button.tag)
  }

  @available(iOS 26.0, *)
  private func configure(_ button: UIButton, _ args: [String: Any]) {
    var config = UIButton.Configuration.glass()
    let symbol = args["symbol"] as? String ?? "xmark"
    let pointSize = CGFloat(args["symbolSize"] as? Double ?? 19)
    config.image = UIImage(
      systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize))
    config.cornerStyle = .capsule
    config.contentInsets = .zero
    if let argb = args["color"] as? Int {
      config.baseForegroundColor = Self.color(argb)
    }
    button.configuration = config
    button.overrideUserInterfaceStyle = (args["dark"] as? Bool ?? false) ? .dark : .light
  }

  /// Systemowy wybór godziny nad Flutterem. Odpowiedź: minuty od północy, nil po anulowaniu, a błąd „unavailable”,
  /// gdy nie da się go pokazać (wtedy aplikacja pokazuje swoje kółka).
  private func pickTime(_ args: [String: Any], _ result: @escaping FlutterResult) {
    if timePicker != nil {
      // Drugie stuknięcie, zanim okno się pokazało albo schowało.
      result(nil)
      return
    }
    guard #available(iOS 16.0, *), let root = findFlutterView()?.window?.rootViewController else {
      result(FlutterError(code: "unavailable", message: nil, details: nil))
      return
    }
    var presenter = root
    while let next = presenter.presentedViewController {
      presenter = next
    }
    let session = TimePickerSession(args, answer: { minutes in result(minutes) })
    session.closed = { [weak self] in self?.timePicker = nil }
    let navigation = session.makeController()
    navigation.overrideUserInterfaceStyle = (args["dark"] as? Bool ?? false) ? .dark : .light
    if let argb = args["color"] as? Int {
      navigation.view.tintColor = Self.color(argb)
    }
    navigation.modalPresentationStyle = .pageSheet
    if let sheet = navigation.sheetPresentationController {
      // Tylko tyle, ile zajmują kółka i pasek z przyciskami.
      sheet.detents = [.custom(resolver: { _ in 290 })]
      sheet.prefersGrabberVisible = true
    }
    // Przesunięcie okna w dół to anulowanie.
    navigation.presentationController?.delegate = session
    timePicker = session
    presenter.present(navigation, animated: true)
  }

  private static func color(_ argb: Int) -> UIColor {
    UIColor(
      red: CGFloat((argb >> 16) & 0xFF) / 255,
      green: CGFloat((argb >> 8) & 0xFF) / 255,
      blue: CGFloat(argb & 0xFF) / 255,
      alpha: CGFloat((argb >> 24) & 0xFF) / 255)
  }

  /// Widok Fluttera w oknie aplikacji (główny kontroler albo jego dziecko).
  private func findFlutterView() -> UIView? {
    if let view = flutterView, view.window != nil {
      return view
    }
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      for window in windowScene.windows {
        if let controller = Self.flutterController(window.rootViewController) {
          flutterView = controller.view
          return controller.view
        }
      }
    }
    return nil
  }

  private static func flutterController(_ controller: UIViewController?) -> FlutterViewController? {
    guard let controller = controller else { return nil }
    if let flutter = controller as? FlutterViewController {
      return flutter
    }
    for child in controller.children {
      if let flutter = flutterController(child) {
        return flutter
      }
    }
    return nil
  }
}

/// Wybór godziny Apple (`UIDatePicker` z kółkami, jak w budziku) w systemowym oknie od dołu: „Anuluj” i „Gotowe”
/// w pasku, kółka pod nim. Granic (`min`, `max` w minutach od północy) pilnuje tak jak system: kółko poza nimi wraca
/// do najbliższej dozwolonej godziny. 24:00 (`max` = 1440) to 00:00 na kółkach, więc nie używamy `minimumDate`
/// i `maximumDate` (północ byłaby przed początkiem).
private final class TimePickerSession: NSObject {
  private static let endOfDay = 24 * 60

  private let picker = UIDatePicker()
  private let title: String?
  private let initial: Int
  private let minimum: Int
  private let maximum: Int
  private let step: Int
  private var answer: ((Int?) -> Void)?
  private weak var controller: UIViewController?

  /// Okno już zniknęło.
  var closed: (() -> Void)?

  init(_ args: [String: Any], answer: @escaping (Int?) -> Void) {
    title = args["title"] as? String
    initial = args["initial"] as? Int ?? 0
    minimum = args["min"] as? Int ?? 0
    maximum = args["max"] as? Int ?? TimePickerSession.endOfDay - 1
    step = args["step"] as? Int ?? 5
    self.answer = answer
    super.init()
  }

  func makeController() -> UINavigationController {
    let content = UIViewController()
    content.title = title
    let cancel: UIBarButtonItem
    let done: UIBarButtonItem
    if #available(iOS 26.0, *) {
      // Okno ma szkło systemu, a przyciski systemowe znaki zamknięcia i zatwierdzenia.
      cancel = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelPressed))
      done = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(donePressed))
    } else {
      content.view.backgroundColor = .systemBackground
      cancel = UIBarButtonItem(title: "Anuluj", style: .plain, target: self, action: #selector(cancelPressed))
      done = UIBarButtonItem(title: "Gotowe", style: .done, target: self, action: #selector(donePressed))
    }
    cancel.accessibilityLabel = "Anuluj"
    done.accessibilityLabel = "Gotowe"
    content.navigationItem.leftBarButtonItem = cancel
    content.navigationItem.rightBarButtonItem = done

    picker.datePickerMode = .time
    if #available(iOS 13.4, *) {
      picker.preferredDatePickerStyle = .wheels
    }
    picker.locale = Locale(identifier: "pl_PL")
    // Data jest tylko nośnikiem minut od północy, bez strefy i zmiany czasu.
    picker.timeZone = TimeZone(secondsFromGMT: 0)
    picker.minuteInterval = step
    picker.date = Self.date(initial)
    picker.addTarget(self, action: #selector(changed), for: .valueChanged)
    picker.translatesAutoresizingMaskIntoConstraints = false
    content.view.addSubview(picker)
    NSLayoutConstraint.activate([
      picker.topAnchor.constraint(equalTo: content.view.safeAreaLayoutGuide.topAnchor),
      picker.centerXAnchor.constraint(equalTo: content.view.centerXAnchor),
    ])
    let navigation = UINavigationController(rootViewController: content)
    controller = navigation
    return navigation
  }

  private static func date(_ minutes: Int) -> Date {
    Date(timeIntervalSince1970: TimeInterval(minutes % endOfDay * 60))
  }

  /// Godzina na kółkach, w minutach od północy.
  private var shown: Int {
    let day = Self.endOfDay
    let minutes = Int(picker.date.timeIntervalSince1970.rounded()) / 60
    return (minutes % day + day) % day
  }

  /// Godzina z kółek w granicach.
  private var value: Int {
    if shown == 0 && maximum == Self.endOfDay {
      return maximum
    }
    return min(max(shown, minimum), maximum)
  }

  @objc private func changed() {
    let target = value
    if target % Self.endOfDay != shown {
      picker.setDate(Self.date(target), animated: true)
    }
  }

  @objc private func cancelPressed() {
    close(nil)
  }

  @objc private func donePressed() {
    close(value)
  }

  /// Zamyka okno z odpowiedzią dla Fluttera.
  func close(_ minutes: Int?) {
    finish(minutes)
    guard let controller = controller else {
      closed?()
      return
    }
    controller.dismiss(animated: true) { [weak self] in self?.closed?() }
  }

  /// Flutter dostaje odpowiedź dokładnie raz.
  private func finish(_ minutes: Int?) {
    let answer = self.answer
    self.answer = nil
    answer?(minutes)
  }

  fileprivate func dismissedBySwipe() {
    finish(nil)
    closed?()
  }
}

extension TimePickerSession: UIAdaptivePresentationControllerDelegate {
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    dismissedBySwipe()
  }
}
