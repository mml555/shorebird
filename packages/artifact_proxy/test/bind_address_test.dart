import 'dart:io';

import 'package:artifact_proxy/artifact_proxy.dart';
import 'package:test/test.dart';

void main() {
  group('bindAddressFromEnvironment', () {
    test('defaults to every interface', () {
      expect(bindAddressFromEnvironment({}), InternetAddress.anyIPv6);
    });

    test('treats an empty value as unset', () {
      expect(
        bindAddressFromEnvironment({'BIND_ADDRESS': ''}),
        InternetAddress.anyIPv6,
      );
    });

    test('accepts an IPv4 loopback address', () {
      expect(
        bindAddressFromEnvironment({'BIND_ADDRESS': '127.0.0.1'}),
        InternetAddress.loopbackIPv4,
      );
    });

    test('accepts an IPv6 loopback address', () {
      expect(
        bindAddressFromEnvironment({'BIND_ADDRESS': '::1'}),
        InternetAddress.loopbackIPv6,
      );
    });

    test('accepts the IPv4 any address', () {
      expect(
        bindAddressFromEnvironment({'BIND_ADDRESS': '0.0.0.0'}),
        InternetAddress.anyIPv4,
      );
    });

    test('refuses a value with surrounding whitespace', () {
      expect(
        () => bindAddressFromEnvironment({'BIND_ADDRESS': ' 127.0.0.1'}),
        throwsFormatException,
      );
    });

    test('refuses a bracketed IPv6 address', () {
      expect(
        () => bindAddressFromEnvironment({'BIND_ADDRESS': '[::1]'}),
        throwsFormatException,
      );
    });

    test('refuses a host name instead of falling back to every interface', () {
      expect(
        () => bindAddressFromEnvironment({'BIND_ADDRESS': 'localhost'}),
        throwsFormatException,
      );
    });

    test('listens only on the loopback address it is given', () async {
      final server = await HttpServer.bind(
        bindAddressFromEnvironment({'BIND_ADDRESS': '127.0.0.1'}),
        0,
      );
      addTearDown(() => server.close(force: true));
      expect(server.address, InternetAddress.loopbackIPv4);
    });
  });
}
