import 'package:flutter_test/flutter_test.dart';
import 'package:voxphone/sip/models.dart';

void main() {
  group('buildDialUri', () {
    test('adds the domain to a plain number', () {
      expect(buildDialUri('1001', 'pbx.example.com'), 'sip:1001@pbx.example.com');
    });
    test('strips spaces, dashes and brackets', () {
      expect(buildDialUri('+1 (555) 010-2030', 'pbx.example.com'), 'sip:+15550102030@pbx.example.com');
    });
    test('escapes # so it stays inside the user part', () {
      expect(buildDialUri('*97#', 'pbx.example.com'), 'sip:*97%23@pbx.example.com');
    });
    test('keeps an explicit host', () {
      expect(buildDialUri('sip:bob@other.org:5070', 'pbx.example.com'), 'sip:bob@other.org:5070');
    });
    test('rejects URI and header injection', () {
      expect(buildDialUri('1001;transport=udp', 'pbx.example.com'), isNull);
      expect(buildDialUri('1001@host?Subject=x', 'pbx.example.com'), isNull);
      expect(buildDialUri('1001>, <sip:evil@x', 'pbx.example.com'), isNull);
      expect(buildDialUri('', 'pbx.example.com'), isNull);
    });
  });

  group('parseDial (direct IP)', () {
    test('bare IPv4 becomes a direct call', () {
      final t = parseDial('192.168.1.50', 'pbx.example.com')!;
      expect(t.uri, 'sip:192.168.1.50');
      expect(t.explicitHost, isTrue);
    });
    test('IPv4 with port and user', () {
      expect(parseDial('1001@192.168.1.50:5060', null)!.uri, 'sip:1001@192.168.1.50:5060');
      expect(parseDial('192.168.1.50:5070', null)!.uri, 'sip:192.168.1.50:5070');
    });
    test('IPv6 in brackets', () {
      expect(parseDial('[2001:db8::1]:5060', null)!.uri, 'sip:[2001:db8::1]:5060');
      expect(parseDial('1001@[2001:db8::1]', null)!.host, '[2001:db8::1]');
    });
    test('host names keep their dashes', () {
      expect(parseDial('1001@my-pbx.local', null)!.uri, 'sip:1001@my-pbx.local');
    });
    test('a plain number needs a server', () {
      expect(parseDial('1001', null), isNull);
      expect(parseDial('1001', 'pbx.example.com')!.explicitHost, isFalse);
    });
    test('hostOnly drops the port', () {
      expect(hostOnly('PBX.Example.com:5060'), 'pbx.example.com');
      expect(hostOnly('[2001:db8::1]:5060'), '[2001:db8::1]');
    });
  });

  group('SipAccount.validate', () {
    SipAccount ok() => SipAccount(id: '1', user: '1001', domain: 'pbx.example.com');
    test('accepts a normal account', () => expect(ok().validate(), isNull));
    test('requires a valid domain', () => expect((ok()..domain = 'bad host!').validate(), isNotNull));
    test('limits the expiry', () => expect((ok()..expiry = 5).validate(), isNotNull));
    test('does not serialise the password', () {
      final a = ok()..password = 'secret';
      expect(a.toJson().containsKey('password'), isFalse);
      expect(a.toEngine()['password'], 'secret');
    });
  });
}
