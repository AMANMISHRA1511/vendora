import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:vedora_native/api.dart';
import 'package:vedora_native/main.dart' as vedora;

void main() {
  final binding=IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Sign in and navigate using an isolated backend', (tester) async {
    expect(origin,'http://127.0.0.1:8765');
    final seed=Api();
    final email=ownerApp?'pandit@invalid.test':'customer@invalid.test';
    const password='isolated-device-password';
    final profile=object(object(await seed.call('/register',body:{
      'role':'pandit','name':'Sample Pandit','email':'pandit@invalid.test',
      'phone':'+919000000001','password':password,
    }))['user']);
    await seed.call('/pandit/profile',body:{
      'name':'Sample Pandit','city':'Mumbai','specialty':'Ganesh Puja','bio':'Puja services',
      'phone':'+919000000001','price':500,'public_call':true,
    });
    await seed.call('/admin/payment-settings',body:{'merchant_name':'Sample Pandit','allow_offline':true});
    await seed.call('/pandit/slots',body:{'start':DateTime.now().toUtc().add(const Duration(days:5)).toIso8601String()});
    await seed.call('/register',body:{
      'role':'customer','name':'Sample Customer','email':'customer@invalid.test',
      'phone':'+919000000002','password':password,'pandit_id':profile['pandit_code'],
    });
    await seed.logout();
    vedora.main();
    Future<void> visible(Finder finder) async {
      for(var i=0;i<80 && finder.evaluate().isEmpty;i++){
        await tester.pump(const Duration(milliseconds:150));
        await Future<void>.delayed(const Duration(milliseconds:100));
      }
      expect(finder,findsWidgets);
    }
    Future<void> tap(Finder finder) async {
      await visible(finder);
      await tester.ensureVisible(finder.first);
      await tester.pumpAndSettle();
      final target=finder.hitTestable().first;
      expect(target,findsOneWidget);
      await tester.tap(target);
      await tester.pump(const Duration(milliseconds:400));
    }
    await visible(find.text(ownerApp?'Manage availability':'Book appointment'));
    await visible(find.byTooltip('Account'));
    expect(find.textContaining('Reconnecting'),findsNothing);
    expect(find.textContaining('Live connection active'),findsNothing);
    await tap(find.byTooltip('Account'));
    await tap(find.text('Sign in'));
    final fields=find.byType(TextFormField);
    await visible(fields);
    await tester.enterText(fields.at(0),email);
    await tester.enterText(fields.at(1),password);
    await tap(find.text('Continue'));
    await visible(find.text(email));
    await binding.convertFlutterSurfaceToImage();
    await tester.pump();
    await binding.takeScreenshot(ownerApp?'pandit-account':'customer-account');
    await tap(find.byType(NavigationDestination).at(0));
    await visible(find.text(ownerApp?'Manage availability':'Book appointment'));
    await binding.takeScreenshot(ownerApp?'pandit-dashboard':'customer-home');
    if(!ownerApp){
      await tap(find.text('Book appointment'));
      await tap(find.byType(SimpleDialogOption).first);
      final slot=find.byWidgetPredicate((w)=>w is ChoiceChip&&w.key is ValueKey<String>&&(w.key as ValueKey<String>).value.startsWith('slot-'));
      await visible(find.byKey(const ValueKey('duration-60')));
      await visible(slot);
      await tester.scrollUntilVisible(slot,180,scrollable:find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(slot.first);
      await tester.pumpAndSettle();
      await tap(slot.first);
      expect(tester.widget<ChoiceChip>(slot.first).selected,isTrue);
      final next=find.widgetWithText(FilledButton,'Continue to details');
      await tester.scrollUntilVisible(next,180,scrollable:find.byType(Scrollable).first);
      expect(tester.widget<FilledButton>(next).onPressed,isNotNull);
      await tap(next);
      await visible(find.byType(TextFormField));
      await tester.enterText(find.byType(TextFormField).first,'Isolated Android test venue');
      await tap(find.text('Review booking'));
      await tap(find.text('Confirm & continue'));
      await visible(find.text('Booking confirmed'));
      final saved=records(await seed.call('/orders'));
      expect(saved.any((order)=>order['kind']=='appointment'&&order['status']=='confirmed'),isTrue);
      await binding.takeScreenshot('customer-booking');
      await tester.scrollUntilVisible(find.text('View my orders'),240,scrollable:find.byType(Scrollable).first);
      await tap(find.text('View my orders'));
    }
    await tap(find.byType(NavigationDestination).at(1));
    await visible(find.text(ownerApp?'Bookings & availability':'My bookings'));
    await tap(find.byType(NavigationDestination).at(2));
    await visible(find.text('Puja essentials').first);
    await tap(find.byType(NavigationDestination).at(3));
    await visible(find.text(ownerApp?'Sample Customer':'Start conversation'));
    await tap(find.byType(NavigationDestination).at(4));
    await tester.scrollUntilVisible(find.text('Sign out'),240,scrollable:find.byType(Scrollable).first);
    await tap(find.text('Sign out'));
    await visible(find.text('Create account'));
  });
}
