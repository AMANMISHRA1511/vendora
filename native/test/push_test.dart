import 'package:flutter_test/flutter_test.dart';
import 'package:vedora_native/push.dart';
void main(){
 test('push activation requires a real configuration and authenticated account',(){
  expect(canEnablePush({'staging':true,'push_ready':true},'one',true),isFalse);
  expect(canEnablePush({'push_ready':true},'',true),isFalse);
  expect(canEnablePush({'push_ready':true},'one',false),isFalse);
  expect(canEnablePush({'push_ready':false},'one',true),isFalse);
  expect(canEnablePush({'push_ready':true},'one',true),isTrue);
 });
}
