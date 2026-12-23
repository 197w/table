import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// Ikona z pliku SVG. Odpowiednik [IconData] dla ikon Phosphor.
@immutable
class AppIconData {
  const AppIconData(this.asset);

  final String asset;

  /// Ta sama ikona w wersji duotone: kontur i lekkie wypełnienie w tym samym kolorze.
  /// Na wybrane zakładki, puste ekrany, powiadomienia i duże ikony. Ikony „-fill” zostają bez zmian.
  AppIconData get duotone => asset.endsWith('-fill.svg') || asset.contains('/duotone/')
      ? this
      : AppIconData(asset.replaceFirst('assets/icons/', 'assets/icons/duotone/'));

  @override
  bool operator ==(Object other) => other is AppIconData && other.asset == asset;

  @override
  int get hashCode => asset.hashCode;
}

/// Rysuje [AppIconData] jak [Icon]: rozmiar i kolor domyślnie z [IconTheme],
/// więc ikony w przyciskach i dolnym menu dostają kolory z motywu.
class Glyph extends StatelessWidget {
  const Glyph(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
  });

  final AppIconData icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final size = this.size ?? theme.size ?? 24;
    final color = this.color ?? theme.color ?? const Color(0xFF000000);
    final opacity = theme.opacity ?? 1;
    final svg = SvgPicture.asset(
      icon.asset,
      package: 'table_core',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(
        color.withValues(alpha: color.a * opacity),
        BlendMode.srcIn,
      ),
      excludeFromSemantics: true,
    );
    // Jak w [Icon]: Center pozwala zachować rozmiar ikony, gdy rodzic wymusza
    // większy obszar, na przykład kafelek w ustawieniach.
    final box = SizedBox(
      width: size,
      height: size,
      child: Center(child: svg),
    );
    final label = semanticLabel;
    return label == null
        ? ExcludeSemantics(child: box)
        : Semantics(label: label, child: box);
  }
}

/// Ikony Phosphor z Iconify, pobrane skillem better-icons do assets/icons.
/// Nowa ikona: `npx better-icons get ph:<nazwa> > assets/icons/<nazwa>.svg`,
/// `npx better-icons get ph:<nazwa>-duotone > assets/icons/duotone/<nazwa>.svg` i wpis poniżej.
abstract final class AppIcons {
  static const addressBook = AppIconData('assets/icons/address-book.svg');
  static const alarm = AppIconData('assets/icons/alarm.svg');
  static const armchair = AppIconData('assets/icons/armchair.svg');
  static const arrowLeft = AppIconData('assets/icons/arrow-left.svg');
  static const arrowUpRight = AppIconData('assets/icons/arrow-up-right.svg');
  static const arrowsClockwise = AppIconData('assets/icons/arrows-clockwise.svg');
  static const arrowsMerge = AppIconData('assets/icons/arrows-merge.svg');
  static const arrowsSplit = AppIconData('assets/icons/arrows-split.svg');
  static const briefcase = AppIconData('assets/icons/briefcase.svg');
  static const cashRegister = AppIconData('assets/icons/cash-register.svg');
  static const clockUser = AppIconData('assets/icons/clock-user.svg');
  static const coins = AppIconData('assets/icons/coins.svg');
  static const fileText = AppIconData('assets/icons/file-text.svg');
  static const fileArrowDown = AppIconData('assets/icons/file-arrow-down.svg');
  static const fileCsv = AppIconData('assets/icons/file-csv.svg');
  static const handCoins = AppIconData('assets/icons/hand-coins.svg');
  static const hourglass = AppIconData('assets/icons/hourglass-medium.svg');
  static const downloadSimple = AppIconData('assets/icons/download-simple.svg');
  static const key = AppIconData('assets/icons/key.svg');
  static const phoneX = AppIconData('assets/icons/phone-x.svg');
  static const puzzlePiece = AppIconData('assets/icons/puzzle-piece.svg');
  static const robot = AppIconData('assets/icons/robot.svg');
  static const mapTrifold = AppIconData('assets/icons/map-trifold.svg');
  static const piggyBank = AppIconData('assets/icons/piggy-bank.svg');
  static const sealPercent = AppIconData('assets/icons/seal-percent.svg');
  static const userCircle = AppIconData('assets/icons/user-circle.svg');
  static const userCircleFill = AppIconData('assets/icons/user-circle-fill.svg');
  static const userCirclePlus = AppIconData('assets/icons/user-circle-plus.svg');
  static const bell = AppIconData('assets/icons/bell.svg');
  static const bicycle = AppIconData('assets/icons/bicycle.svg');
  static const bellSlash = AppIconData('assets/icons/bell-slash.svg');
  static const bookOpen = AppIconData('assets/icons/book-open-text.svg');
  static const bowlFood = AppIconData('assets/icons/bowl-food.svg');
  static const blueprint = AppIconData('assets/icons/blueprint.svg');
  static const bug = AppIconData('assets/icons/bug.svg');
  static const calendar = AppIconData('assets/icons/calendar-blank.svg');
  static const camera = AppIconData('assets/icons/camera.svg');
  static const callBell = AppIconData('assets/icons/call-bell.svg');
  static const calendarCheck = AppIconData('assets/icons/calendar-check.svg');
  static const calendarDots = AppIconData('assets/icons/calendar-dots.svg');
  static const calendarDotsFill = AppIconData('assets/icons/calendar-dots-fill.svg');
  static const calendarPlus = AppIconData('assets/icons/calendar-plus.svg');
  static const calendarX = AppIconData('assets/icons/calendar-x.svg');
  static const car = AppIconData('assets/icons/car-profile.svg');
  static const caretDown = AppIconData('assets/icons/caret-down.svg');
  static const caretLeft = AppIconData('assets/icons/caret-left.svg');
  static const caretUp = AppIconData('assets/icons/caret-up.svg');
  static const caretRight = AppIconData('assets/icons/caret-right.svg');
  static const chartBar = AppIconData('assets/icons/chart-bar.svg');
  static const chartBarHorizontal = AppIconData('assets/icons/chart-bar-horizontal.svg');
  static const chartPie = AppIconData('assets/icons/chart-pie-slice.svg');
  static const chartLineUp = AppIconData('assets/icons/chart-line-up.svg');
  static const chatCircle = AppIconData('assets/icons/chat-circle-text.svg');
  static const chatText = AppIconData('assets/icons/chat-text.svg');
  static const check = AppIconData('assets/icons/check.svg');
  static const checkCircle = AppIconData('assets/icons/check-circle.svg');
  static const chefHat = AppIconData('assets/icons/chef-hat.svg');
  static const circle = AppIconData('assets/icons/circle.svg');
  static const circleHalf = AppIconData('assets/icons/circle-half.svg');
  static const circleHalfTilt = AppIconData('assets/icons/circle-half-tilt.svg');
  // Pierścień z wypełnioną prawą połową w środku (jak w UniFi): motyw systemowy. Własny rysunek, nie Phosphor.
  static const circleHalfInset = AppIconData('assets/icons/circle-half-inset.svg');
  static const clipboardText = AppIconData('assets/icons/clipboard-text.svg');
  static const clockCounterClockwise = AppIconData('assets/icons/clock-counter-clockwise.svg');
  static const clock = AppIconData('assets/icons/clock.svg');
  static const clockBack = AppIconData('assets/icons/clock-counter-clockwise.svg');
  static const close = AppIconData('assets/icons/x.svg');
  static const compass = AppIconData('assets/icons/compass.svg');
  static const compassFill = AppIconData('assets/icons/compass-fill.svg');
  static const heart = AppIconData('assets/icons/heart.svg');
  static const heartFill = AppIconData('assets/icons/heart-fill.svg');
  static const confetti = AppIconData('assets/icons/confetti.svg');
  static const cookingPot = AppIconData('assets/icons/cooking-pot.svg');
  static const copy = AppIconData('assets/icons/copy.svg');
  // Własne ikony w stylu Phosphor (obrys 16 na 256): zaznaczanie, dopasowanie do ekranu, stolik z krzesłami i ściana.
  static const cornersOut = AppIconData('assets/icons/corners-out.svg');
  static const creditCard = AppIconData('assets/icons/credit-card.svg');
  static const cursor = AppIconData('assets/icons/cursor.svg');
  static const deviceMobile = AppIconData('assets/icons/device-mobile.svg');
  static const diningTable = AppIconData('assets/icons/dining-table.svg');
  static const doorOpen = AppIconData('assets/icons/door-open.svg');
  static const envelope = AppIconData('assets/icons/envelope-simple.svg');
  static const dotsVertical = AppIconData('assets/icons/dots-three-vertical.svg');
  static const eye = AppIconData('assets/icons/eye.svg');
  static const eyeSlash = AppIconData('assets/icons/eye-slash.svg');
  static const forkKnife = AppIconData('assets/icons/fork-knife.svg');
  static const funnel = AppIconData('assets/icons/funnel.svg');
  static const gear = AppIconData('assets/icons/gear-six.svg');
  static const gearFill = AppIconData('assets/icons/gear-six-fill.svg');
  static const gpsSlash = AppIconData('assets/icons/gps-slash.svg');
  static const identification = AppIconData('assets/icons/identification-card.svg');
  static const info = AppIconData('assets/icons/info.svg');
  static const list = AppIconData('assets/icons/list-bullets.svg');

  /// Trzy kreski: zwijanie i rozwijanie bocznego menu.
  static const menu = AppIconData('assets/icons/list.svg');
  static const link = AppIconData('assets/icons/link-simple.svg');
  static const lock = AppIconData('assets/icons/lock-simple.svg');
  static const lockOpen = AppIconData('assets/icons/lock-simple-open.svg');
  static const mapPin = AppIconData('assets/icons/map-pin.svg');
  static const megaphone = AppIconData('assets/icons/megaphone.svg');
  static const minus = AppIconData('assets/icons/minus.svg');
  static const minusCircle = AppIconData('assets/icons/minus-circle.svg');
  static const money = AppIconData('assets/icons/money.svg');
  static const monitor = AppIconData('assets/icons/monitor.svg');
  static const moon = AppIconData('assets/icons/moon.svg');
  static const moped = AppIconData('assets/icons/moped.svg');
  static const move = AppIconData('assets/icons/arrows-out-cardinal.svg');
  static const navigation = AppIconData('assets/icons/navigation-arrow.svg');
  static const notePencil = AppIconData('assets/icons/note-pencil.svg');
  static const package = AppIconData('assets/icons/package.svg');
  static const password = AppIconData('assets/icons/password.svg');
  static const pencil = AppIconData('assets/icons/pencil-simple.svg');
  static const phone = AppIconData('assets/icons/phone.svg');
  static const phoneSwap = AppIconData('assets/icons/swap.svg');
  static const plus = AppIconData('assets/icons/plus.svg');
  static const prohibit = AppIconData('assets/icons/prohibit.svg');

  // Własne ikony w stylu Phosphor do drukarek i edytora etykiet (6.11.2026).
  static const printer = AppIconData('assets/icons/printer.svg');
  static const textT = AppIconData('assets/icons/text-t.svg');
  static const textBold = AppIconData('assets/icons/text-b.svg');
  static const textAlignLeft = AppIconData('assets/icons/text-align-left.svg');
  static const textAlignCenter = AppIconData('assets/icons/text-align-center.svg');
  static const textAlignRight = AppIconData('assets/icons/text-align-right.svg');
  static const lineSegment = AppIconData('assets/icons/line-segment.svg');
  static const image = AppIconData('assets/icons/image.svg');
  static const qrCode = AppIconData('assets/icons/qr-code.svg');
  static const question = AppIconData('assets/icons/question.svg');
  static const receipt = AppIconData('assets/icons/receipt.svg');
  static const shoppingBag = AppIconData('assets/icons/shopping-bag.svg');
  static const rectangle = AppIconData('assets/icons/rectangle.svg');
  static const scales = AppIconData('assets/icons/scales.svg');
  static const refresh = AppIconData('assets/icons/arrow-clockwise.svg');
  static const redo = AppIconData('assets/icons/arrow-clockwise.svg');
  static const search = AppIconData('assets/icons/magnifying-glass.svg');
  static const send = AppIconData('assets/icons/paper-plane-tilt.svg');
  static const shieldWarning = AppIconData('assets/icons/shield-warning.svg');
  static const signIn = AppIconData('assets/icons/sign-in.svg');
  static const signOut = AppIconData('assets/icons/sign-out.svg');
  static const sliders = AppIconData('assets/icons/sliders-horizontal.svg');
  static const sort = AppIconData('assets/icons/arrows-down-up.svg');
  static const squaresFour = AppIconData('assets/icons/squares-four.svg');
  static const star = AppIconData('assets/icons/star.svg');
  static const starFill = AppIconData('assets/icons/star-fill.svg');
  static const storefront = AppIconData('assets/icons/storefront.svg');
  static const sun = AppIconData('assets/icons/sun.svg');
  static const timer = AppIconData('assets/icons/timer.svg');
  static const trash = AppIconData('assets/icons/trash.svg');
  static const truck = AppIconData('assets/icons/truck.svg');
  static const undo = AppIconData('assets/icons/arrow-counter-clockwise.svg');
  static const userCheck = AppIconData('assets/icons/user-check.svg');
  static const userGear = AppIconData('assets/icons/user-gear.svg');
  static const userList = AppIconData('assets/icons/user-list.svg');
  static const userMinus = AppIconData('assets/icons/user-minus.svg');
  static const users = AppIconData('assets/icons/users.svg');
  static const usersThree = AppIconData('assets/icons/users-three.svg');
  static const van = AppIconData('assets/icons/van.svg');
  static const wall = AppIconData('assets/icons/wall.svg');
  static const warning = AppIconData('assets/icons/warning-circle.svg');
  static const xCircle = AppIconData('assets/icons/x-circle.svg');
  static const wifiOff = AppIconData('assets/icons/wifi-slash.svg');
  static const wrench = AppIconData('assets/icons/wrench.svg');

  // Kategorie kuchni w aplikacji gościa i przełącznik widoku listy (karty / wiersze).
  static const avocado = AppIconData('assets/icons/avocado.svg');
  static const bowlSteam = AppIconData('assets/icons/bowl-steam.svg');
  static const bread = AppIconData('assets/icons/bread.svg');
  static const cards = AppIconData('assets/icons/cards.svg');
  static const carrot = AppIconData('assets/icons/carrot.svg');
  static const cheese = AppIconData('assets/icons/cheese.svg');
  static const coffee = AppIconData('assets/icons/coffee.svg');
  static const fire = AppIconData('assets/icons/fire.svg');
  static const fireSimple = AppIconData('assets/icons/fire-simple.svg');
  static const fish = AppIconData('assets/icons/fish.svg');
  static const fishSimple = AppIconData('assets/icons/fish-simple.svg');
  static const grains = AppIconData('assets/icons/grains.svg');
  static const hamburger = AppIconData('assets/icons/hamburger.svg');
  static const pepper = AppIconData('assets/icons/pepper.svg');
  static const pizza = AppIconData('assets/icons/pizza.svg');
  static const plant = AppIconData('assets/icons/plant.svg');
  static const rows = AppIconData('assets/icons/rows.svg');
  static const shrimp = AppIconData('assets/icons/shrimp.svg');
  static const wine = AppIconData('assets/icons/wine.svg');
}
