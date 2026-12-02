import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vedora_native/forms.dart';
import 'package:vedora_native/payment_settings.dart';

void main() {
  testWidgets('Registration requires the Pandit code and trims pasted values', (tester) async {
    Map<String,dynamic>? result;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(body:TextButton(
      onPressed:() async {
        result=await Navigator.push<Map<String,dynamic>>(context,MaterialPageRoute(builder:(_)=>const FieldsPage(
          title:'Create account',fields:[FieldSpec('pandit_id','Pandit code')])));
      },child:const Text('Register'))))));
    await tester.tap(find.text('Register'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Required'),findsOneWidget);
    await tester.enterText(find.byType(TextFormField),' VD-1234-ABCD ');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(result?['pandit_id'],'VD-1234-ABCD');
  });

  testWidgets('Merchant explicitly enables pay later', (tester) async {
    Map<String,dynamic>? saved;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(body:TextButton(
      onPressed:() async {
        saved=await Navigator.push<Map<String,dynamic>>(context,MaterialPageRoute(builder:(_)=>const PaymentSettingsPage(
          initial:{'merchant_name':'Merchant A','advance_percent':30,'allow_offline':0})));
      },child:const Text('Settings'))))));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow pay later'));
    final save=find.text('Save payment settings');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved?['allow_offline'],true);
    expect(saved?['upi_id'],'');
  });
}
