/// Extract whole numeric runs. Joining fragments can turn a phone number and
/// a pickup code into a plausible order number.
class PickupOrders {
  const PickupOrders._(this.orders, this.truncated);

  static const limit = 5;
  final List<String> orders;
  final bool truncated;

  static final _digits = RegExp(r'\d+');
  static final _phone = RegExp(r'^(?:0086|86)?1[3-9]\d{9}$');
  static final _otherLabel = RegExp(
    r'(?:取[餐件货]码|提货码|开柜码|验证码|密码|手机号?|电话|联系号码|尾号|运单号|快递单号|柜门号?)\s*(?:是|为)?[：:#\s-]*$',
  );
  static final _orderLabel = RegExp(
    r'(?:订单(?:编号|号码?)?|单号|order(?:[ _-]?(?:id|sn|no\.?))?)\s*(?:是|为)?[：:#=\s-]*$',
    caseSensitive: false,
  );

  static bool isCandidate(String number) =>
      RegExp(r'^\d{9,32}$').hasMatch(number) && !_phone.hasMatch(number);

  factory PickupOrders.parse(String text) {
    final normalized = text.replaceAllMapped(
      RegExp('[０-９]'),
      (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0),
    );
    final found = <String>{};
    for (final match in _digits.allMatches(normalized)) {
      final number = match[0]!;
      if (!isCandidate(number)) {
        continue;
      }
      final prefix = normalized.substring(
        (match.start - 32).clamp(0, match.start),
        match.start,
      );
      if (_otherLabel.hasMatch(prefix)) continue;
      if (number.length < 12 && !_orderLabel.hasMatch(prefix)) continue;
      found.add(number);
      if (found.length > limit) {
        return PickupOrders._(found.take(limit).toList(), true);
      }
    }
    return PickupOrders._(found.toList(), false);
  }
}
