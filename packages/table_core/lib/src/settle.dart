import 'formatters.dart';

/// Co nie zgadza się z polem „Otrzymano” przy zamykaniu rachunku gotówką (21.12.2026, prośba użytkownika: „nie można
/// zamknąć rachunku bez wpisania kwoty”, „komunikat, jeśli kwota wpisana jest niższa niż powinna być”).
/// [received] null: nic nie wpisano. Zwraca null, gdy rachunek można zamknąć.
String? receivedProblem({required int? received, required int due, int tip = 0}) {
  final expected = due + tip;
  if (expected <= 0) return null;
  if (received == null) return 'Wpisz kwotę, którą dał gość.';
  if (received >= expected) return null;
  return 'Za mało: brakuje ${Fmt.price(expected - received)}. Powinno być co najmniej ${Fmt.price(expected)}.';
}
