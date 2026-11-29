import 'dart:io';

/// The address `bin/server.dart` listens on, from `BIND_ADDRESS`.
///
/// Unset or empty means every interface, IPv4 and IPv6
/// ([InternetAddress.anyIPv6]), which the Docker deployment needs.
/// Anything else must be an IP address literal such as `127.0.0.1` or `::1`;
/// a host name is refused rather than resolved, so a typo cannot quietly fall
/// back to every interface.
InternetAddress bindAddressFromEnvironment(Map<String, String> environment) {
  final value = environment['BIND_ADDRESS'];
  if (value == null || value.isEmpty) return InternetAddress.anyIPv6;
  final address = InternetAddress.tryParse(value);
  if (address == null) {
    throw FormatException(
      'BIND_ADDRESS must be an IP address (for example 127.0.0.1), '
      'not a host name',
      value,
    );
  }
  return address;
}
