import 'package:flutter_test/flutter_test.dart';
import 'package:vedora_native/api.dart';
void main(){
 test('preview forbids actual payment',(){expect(paymentModes({'staging':true,'online':true,'manual':true,'offline':true}),isEmpty);});
 test('test gateway is not offered',(){expect(paymentModes({'online':true,'gateway_test':true,'offline':true}),['offline']);});
 test('verified HTTPS onboarding only',(){expect(verifierUri({'available':true,'kyc_ready':true,'verification_url':'http://example.test'}),isNull);expect(verifierUri({'available':false,'kyc_ready':true,'verification_url':'https://example.test'}),isNull);expect(verifierUri({'available':true,'kyc_ready':true,'verification_url':'https://example.test/verify'})?.host,'example.test');});
 test('amounts use paise',(){expect(money(79900),'₹799');expect(money(1050),'₹10.50');});
}
