import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'media.dart';
import 'package:file_picker/file_picker.dart';
import 'package:local_auth/local_auth.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:url_launcher/url_launcher.dart';
import 'package:http/http.dart' as http;
import 'api.dart';
import 'design.dart';
import 'forms.dart';
import 'checkout.dart';
import 'notifications.dart';
import 'push.dart';
import 'payment_settings.dart';

final api=Api();
void main()=>runApp(MaterialApp(debugShowCheckedModeBanner:false,title:ownerApp?'Vedora Pandit':'Vedora Customer',theme:vedoraTheme(),home:const Home(),builder:(context,child)=>AppLock(child:child!)));

class AppLock extends StatefulWidget {
 final Widget child;
 const AppLock({super.key,required this.child});
 static _AppLockState of(BuildContext context)=>context.findAncestorStateOfType<_AppLockState>()!;
 @override State<AppLock> createState()=>_AppLockState();
}
class _AppLockState extends State<AppLock> with WidgetsBindingObserver {
 final auth=LocalAuthentication();
 final pinInput=TextEditingController();
 static const key='device_app_lock_v2',attemptKey='device_app_lock_attempts';
 bool ready=false,enabled=false,locked=true,authenticating=false,covered=false,checkingPin=false;
 String pin='',error='';
 int delay=0,failures=0,blockedUntil=0;
 DateTime? backgrounded;
 @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);restore();}
 Future<void> restore()async{
  try{
   final raw=await api.storage.read(key:key);
   final old=await api.storage.read(key:'device_app_lock');
   final c=raw==null?{'enabled':old=='true'}:object(jsonDecode(raw));
   final attempts=object(jsonDecode(await api.storage.read(key:attemptKey)??'{}'));
   if(!mounted)return;
   setState((){enabled=c['enabled']==true;pin=str(c['pin']);delay=(c['delay'] as num?)?.toInt()??0;failures=(attempts['failures'] as num?)?.toInt()??0;blockedUntil=(attempts['until'] as num?)?.toInt()??0;locked=enabled;ready=true;error='';});
  }catch(_){if(mounted)setState(()=>error='Secure storage unavailable. Reopen the app.');}
 }
 Future<bool> verify()async{
  if(authenticating)return false;
  setState(()=>authenticating=true);
  try{return await auth.authenticate(localizedReason:'Confirm your device security for Vedora',options:const AuthenticationOptions(stickyAuth:true));}
  catch(_){if(mounted)setState(()=>error='Device authentication unavailable. Set a screen lock in phone settings.');return false;}
  finally{if(mounted)setState(()=>authenticating=false);}
 }
 Future<void> resetAttempts()async{await api.storage.delete(key:attemptKey);failures=0;blockedUntil=0;}
 Future<void> unlock()async{
  if(!await verify()||!mounted)return;
  try{await resetAttempts();}catch(_){}
  if(mounted)setState((){locked=false;error='';pinInput.clear();});
 }
 Future<void> unlockPin()async{
  if(checkingPin||pin.isEmpty)return;
  if(DateTime.now().millisecondsSinceEpoch<blockedUntil){setState(()=>error='Too many attempts. Wait 30 seconds or use device security.');return;}
  setState(()=>checkingPin=true);
  try{
   final entered=pinInput.text;int mismatch=entered.length^pin.length;
   for(var i=0;i<pin.length;i++){mismatch|=pin.codeUnitAt(i)^(i<entered.length?entered.codeUnitAt(i):0);}
   pinInput.clear();
   if(mismatch==0){await resetAttempts();if(mounted)setState((){locked=false;error='';});return;}
   failures++;
   if(failures>=5){blockedUntil=DateTime.now().millisecondsSinceEpoch+30000;failures=0;}
   await api.storage.write(key:attemptKey,value:jsonEncode({'failures':failures,'until':blockedUntil}));
   if(mounted)setState(()=>error=blockedUntil>DateTime.now().millisecondsSinceEpoch?'Too many attempts. Wait 30 seconds or use device security.':'Incorrect PIN.');
  }catch(_){if(mounted)setState(()=>error='Could not verify PIN securely. Use device security.');}
  finally{if(mounted)setState(()=>checkingPin=false);}
 }
 Future<void> configure(BuildContext source)async{
  if(!ready||authenticating||!await verify()||!source.mounted||!mounted)return;
  var nextEnabled=enabled,nextDelay=delay,usePin=pin.isNotEmpty;
  final p=TextEditingController(),confirmation=TextEditingController();
  String warning='';
  final accepted=await showDialog<bool>(context:source,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(title:const Text('Vedora security'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
   SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('App lock'),value:nextEnabled,onChanged:(v)=>update(()=>nextEnabled=v)),
   if(nextEnabled)...[
    SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Separate 6-digit PIN'),subtitle:const Text('Phone fingerprint, face or passcode remains a recovery option.'),value:usePin,onChanged:(v)=>update(()=>usePin=v)),
    if(usePin)...[
     TextField(controller:p,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:pin.isEmpty?'New PIN':'Change PIN (optional)')),
     TextField(controller:confirmation,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Confirm PIN')),
    ],
    DropdownButtonFormField<int>(initialValue:nextDelay,decoration:const InputDecoration(labelText:'Lock after leaving app'),items:const [DropdownMenuItem(value:0,child:Text('Immediately')),DropdownMenuItem(value:30,child:Text('30 seconds')),DropdownMenuItem(value:60,child:Text('1 minute')),DropdownMenuItem(value:300,child:Text('5 minutes'))],onChanged:(v)=>update(()=>nextDelay=v??0)),
   ],
   if(warning.isNotEmpty)Text(warning,style:TextStyle(color:Theme.of(ctx).colorScheme.error)),
  ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:(){
   if(nextEnabled&&usePin&&(p.text.isNotEmpty||pin.isEmpty)&&(!RegExp(r'^\d{6}$').hasMatch(p.text)||p.text!=confirmation.text)){update(()=>warning='Enter and confirm a matching 6-digit PIN.');return;}
   Navigator.pop(ctx,true);
  },child:const Text('Save'))])));
  final nextPin=nextEnabled&&usePin?(p.text.isEmpty?pin:p.text):'';
  p.dispose();confirmation.dispose();
  if(accepted!=true||!mounted)return;
  try{
   await api.storage.write(key:key,value:jsonEncode({'enabled':nextEnabled,'delay':nextDelay,'pin':nextPin}));
   await resetAttempts();
   if(mounted)setState((){enabled=nextEnabled;delay=nextDelay;pin=nextPin;locked=false;covered=false;error='';});
  }catch(_){if(mounted)setState(()=>error='Could not save app lock setting.');}
 }
 @override void didChangeAppLifecycleState(AppLifecycleState state){
  if(!enabled||authenticating||!mounted)return;
  if(state==AppLifecycleState.inactive||state==AppLifecycleState.hidden||state==AppLifecycleState.paused){
   backgrounded??=DateTime.now();FocusManager.instance.primaryFocus?.unfocus();
   setState((){covered=true;if(delay==0)locked=true;});
  }else if(state==AppLifecycleState.resumed){
   final elapsed=backgrounded==null?0:DateTime.now().difference(backgrounded!).inSeconds;
   setState((){if(backgrounded!=null&&elapsed>=delay)locked=true;covered=false;backgrounded=null;});
  }
 }
 @override void dispose(){WidgetsBinding.instance.removeObserver(this);pinInput.dispose();super.dispose();}
 @override Widget build(BuildContext context)=>Stack(fit:StackFit.expand,children:[
  ExcludeSemantics(excluding:!ready||locked||covered,child:ExcludeFocus(excluding:!ready||locked||covered,child:IgnorePointer(ignoring:!ready||locked||covered,child:widget.child))),
  if(!ready||locked||covered)Material(color:Theme.of(context).scaffoldBackgroundColor,child:SafeArea(child:Center(child:SingleChildScrollView(padding:const EdgeInsets.all(28),child:Column(mainAxisSize:MainAxisSize.min,children:[
   const Icon(Icons.lock_outline,size:64),const SizedBox(height:20),const Text('Vedora app lock',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold)),
   if(error.isNotEmpty)Text(error,textAlign:TextAlign.center),
   if(ready&&!covered&&pin.isNotEmpty)...[
    TextField(controller:pinInput,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Vedora PIN'),onSubmitted:(_)=>unlockPin()),
    FilledButton(onPressed:checkingPin?null:unlockPin,child:const Text('Unlock with PIN')),
   ],
   if(ready&&!covered)FilledButton.icon(onPressed:authenticating?null:unlock,icon:const Icon(Icons.fingerprint),label:const Text('Unlock with device security'))
   else if(!ready&&error.isNotEmpty)TextButton(onPressed:restore,child:const Text('Try again'))
   else if(!ready)const CircularProgressIndicator(),
  ]))))),
 ]);
}

class Home extends StatefulWidget{
 const Home({super.key});
 @override State<Home> createState()=>_HomeState();
}
class _HomeState extends State<Home> with WidgetsBindingObserver{
 int tab=0, unread=0;
 List<Json> alerts=[];
 String inboxUser='';
 bool busy=false,loaded=false,live=false,queued=false,disposed=false;
 Completer<void>? backgroundRefresh;
 bool foregroundPending=false;
 String error='';
 Json site={},cfg={},user={},admin={};
 List<Json> pandits=[],products=[],orders=[],slots=[],chats=[];
 late final LiveFeed feed;
 late final PushController push;
 bool pushOpenPending=false;
 Timer? fallback,debounce,callWatch;
 bool get signedIn=>user['id']!=null;
 bool get isAdmin=>user['role']=='admin';
 String get calendarPath=>isAdmin?'/owner':'/pandit';
 static const registrationBuild=bool.fromEnvironment('REGISTRATION_BUILD');
 bool get accountMode=>registrationBuild||cfg['accounts_only']==true;
 bool get preview=>registrationBuild||!loaded||previewConfig(cfg);
 String get ownerName=>site['ready']==true?str(site['name'],'Pandit Ji'):'Pandit Ji';
 List<Json> get customers=>records(admin['users']).where((u)=>u['role']=='customer').toList();
 Json get metrics=>object(admin['metrics']);
 @override void initState(){
  super.initState();
  WidgetsBinding.instance.addObserver(this);
  feed=LiveFeed(api,requestRefresh,(v){live=v;});
  push=PushController(api,refresh:requestRefresh,opened:(){if(mounted&&!disposed){pushOpenPending=true;requestRefresh();}},report:(message){if(mounted&&!disposed)notify(message);});
  push.initialize().then((_) {if(mounted&&!disposed)requestRefresh();});
  load(quiet:true);
  callWatch=Timer.periodic(const Duration(seconds:4),(_)=>checkIncomingCalls());
  fallback=Timer.periodic(const Duration(seconds:5),(_){if((!loaded||!live)&&WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed&&!busy&&!foregroundPending&&backgroundRefresh==null)requestRefresh();});
 }
 @override void didChangeAppLifecycleState(AppLifecycleState state){
  if(state==AppLifecycleState.resumed){if(!preview&&feed.stopped)feed.start();requestRefresh();unawaited(checkIncomingCalls());}
  else if(state==AppLifecycleState.paused||state==AppLifecycleState.detached){feed.stop();}
 }
 @override void dispose(){disposed=true;WidgetsBinding.instance.removeObserver(this);debounce?.cancel();fallback?.cancel();callWatch?.cancel();feed.stop();push.dispose();super.dispose();}
 void requestRefresh(){
  if(disposed)return;
  queued=true;debounce?.cancel();
  debounce=Timer(const Duration(milliseconds:300),(){if(mounted&&!busy&&!foregroundPending&&backgroundRefresh==null){queued=false;load(quiet:true);}});
 }
 void notify(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
 Future<bool> run(Future<void> Function() f,{bool quiet=false})async{
  if(disposed||busy||foregroundPending)return false;
  if(backgroundRefresh!=null){
   if(quiet){queued=true;return false;}
   foregroundPending=true;
   try{await backgroundRefresh!.future;}finally{foregroundPending=false;}
   if(disposed||!mounted||busy)return false;
  }
  if(quiet){
   final done=Completer<void>();backgroundRefresh=done;
   try{await f();return true;}catch(e){if(mounted&&!loaded)setState(()=>error=e.toString().replaceFirst('Exception: ',''));return false;}
   finally{backgroundRefresh=null;done.complete();if(mounted&&!disposed&&queued&&!foregroundPending)requestRefresh();}
  }
  setState((){busy=true;if(!quiet)error='';});
  try{await f();return true;}
  catch(e){if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));return false;}
  finally{if(mounted&&!disposed){setState(()=>busy=false);if(queued)requestRefresh();}}
 }
 Future<void> load({bool quiet=false})async{
  await run(()async{
   final initial=await Future.wait([api.call('/config'),api.call('/me')]);
   final config=object(initial[0]);
   final me=object(object(initial[1])['user']);
   final accounts=registrationBuild||config['accounts_only']==true;
   final catalog=accounts?<dynamic>[]:await Future.wait([api.call('/site'),api.call('/pandits'),api.call('/products')]);
   final linked=object(me['pandit']);
   final nextSite=ownerApp&&me['id']!=null?{...me,'ready':true}:me['role']=='customer'?{...linked,'ready':linked.isNotEmpty}:accounts?<String,dynamic>{}:object(catalog[0]);
   final adminSession=me['role']=='admin';
   final allowed=ownerApp?(adminSession||me['role']=='pandit'):me['role']=='customer';
   final nextUser=allowed?me:<String,dynamic>{};
   final ps=accounts?(linked.isEmpty?<Json>[]:[linked]):records(catalog[1]);
   final pr=accounts?<Json>[]:records(catalog[2]);
   final session=nextUser['id']!=null && !accounts;
   final results=await Future.wait<dynamic>([
    if(ownerApp&&session)api.call('/pandit/dashboard') else Future.value(<String,dynamic>{}),
    if(ownerApp&&nextUser['id']!=null)api.call('/pandit/customers') else Future.value(<Json>[]),
    if(ownerApp&&session&&adminSession)api.call('/owner/calendar') else Future.value(<Json>[]),
    if(!ownerApp&&session)api.call('/orders') else Future.value(<Json>[]),
    if(session)api.call('/chats') else Future.value(<Json>[]),
    if(session)api.call('/notifications') else Future.value(<String,dynamic>{}),
   ]);
   final nextAdmin=object(results[0]);
   if(ownerApp)nextAdmin['users']=records(results[1]);
   final nextSlots=ownerApp&&session?(adminSession?records(results[2]):records(nextAdmin['slots'])):<Json>[];
   final nextOrders=ownerApp?records(nextAdmin['orders']):records(results[3]);
   final nextChats=records(results[4]);
   final inbox=object(results[5]);
   final nextAlerts=records(inbox['items']);
   if(ownerApp)nextAdmin['notifications']=nextAlerts;
   final nextUnread=(inbox['unread'] as num?)?.toInt()??0;
   final newAlert=inboxUser==str(nextUser['id'])&&nextUnread>unread;
   if(mounted)setState((){alerts=nextAlerts;unread=nextUnread;inboxUser=str(nextUser['id']);cfg=config;site=nextSite;user=nextUser;pandits=ps;products=pr;admin=nextAdmin;slots=nextSlots;orders=nextOrders;chats=nextChats;loaded=true;error='';});
   if(mounted&&!disposed&&!preview&&feed.stopped&&WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed)feed.start();
   if(mounted&&!disposed&&preview&&!feed.stopped)feed.stop();
   if(newAlert&&mounted&&nextAlerts.isNotEmpty)notify(str(nextAlerts.first['title'],'New notification'));
   if(mounted&&!disposed){
    await push.restore(config,str(nextUser['id']));
    if(mounted)setState((){});
    if(pushOpenPending&&nextUser['id']!=null&&mounted){pushOpenPending=false;WidgetsBinding.instance.addPostFrameCallback((_) async {if(!mounted||disposed||!signedIn)return;await checkIncomingCalls();if(mounted&&!disposed&&signedIn&&!VedoraCall.active)openNotifications();});}
   }
  },quiet:quiet);
 }
 bool allowLive(){
  if(!loaded){notify('Connecting to Vedora. Please try again shortly.');return false;}
  if(preview){notify(accountMode?'Bookings and payments are pending activation.':'The production service is not activated. No real information is collected in this preview.');return false;}
  return true;
 }
 void go(int n){setState(()=>tab=n);if(ownerApp&&signedIn&&n==3)requestRefresh();}
 Future<Json?> form(String title,List<FieldSpec> fields,{Json initial=const {},String button='Continue'})=>Navigator.push<Json>(context,MaterialPageRoute(builder:(_)=>FieldsPage(title:title,fields:fields,initial:initial,button:button)));
 Future<void> auth(bool register)async{
  if(!accountMode && !allowLive())return;
  final d=await form(register?'Create account':'Sign in',[
   if(register&&!ownerApp)const FieldSpec('pandit_id','Code shared by your Pandit'),
   if(register)const FieldSpec('name','Full name'),
   const FieldSpec('email','Email',keyboard:TextInputType.emailAddress),
   if(register)const FieldSpec('phone','Mobile number',keyboard:TextInputType.phone),
   const FieldSpec('password','Password',secret:true),
   if(register)const FieldSpec('confirm_password','Confirm password',secret:true),
  ]);
  if(d==null||!mounted)return;
  if(register&&d['password']!=d['confirm_password']){notify('Passwords do not match.');return;}
  final payload={...d}..remove('confirm_password');
  if(register)payload['role']=ownerApp?'pandit':'customer';
  final ok=await run(()async{await api.call(register?'/register':ownerApp?'/pandit/login':'/customer/login',body:payload);});
  if(ok&&mounted){if(!preview)feed.start();await load();}
 }
 Future<void> choosePandit()async{
  final data=await form('Link your Pandit',[const FieldSpec('pandit_id','Code shared by your Pandit')]);
  if(data==null||!mounted)return;
  if(await run(()async{await api.call('/customer/pandit',body:data);})&&mounted)await load();
 }
 Future<bool> requireAccount()async{
  if(!allowLive())return false;
  if(!signedIn)await auth(false);
  return mounted&&signedIn;
 }
 Future<void> openNotifications()async{
  if(!signedIn){notify('Sign in to view your notifications.');return;}
  await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>NotificationsPage(api:api)));
  if(mounted)await load();
 }
 Future<void> logout()async{
  await run(()async{await push.logout();await api.logout();if(mounted)setState((){user={};admin={};orders=[];slots=[];chats=[];alerts=[];unread=0;inboxUser='';});});
  if(mounted){if(!preview)feed.start();await load();}
 }
 Iterable<String> servicesFor(Json pandit)=>str(pandit['specialty']).split(RegExp(r'[,;\n]')).map((name)=>name.trim()).where((name)=>name.isNotEmpty);
 List<String> serviceNames()=>pandits.expand(servicesFor).toSet().toList();
 Iterable<Json> providersFor(String ceremony)=>pandits.where((pandit)=>servicesFor(pandit).contains(ceremony));
 String serviceArt(String service){
  final n=service.toLowerCase();
  if(n.contains('ganesh'))return 'ganesh';
  if(n.contains('griha'))return 'griha';
  if(n.contains('havan')||n.contains('yajna'))return 'havan';
  if(n.contains('satya'))return 'satya';
  return 'puja';
 }
 Future<void> book([String? ceremony, Json initial=const {}])async{
  if(!await requireAccount())return;
  if(pandits.isEmpty){notify('No owner has published services yet.');return;}
  final names=serviceNames();
  if(names.isEmpty){notify('Your Pandit has not published puja services yet. Contact them to set up a service and price.');return;}
  if(ceremony==null){
   ceremony=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(title:const Text('Select a puja'),children:[for(final n in names)SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,n),child:Text(n))]));
  }
  if(ceremony==null||!mounted)return;
  final providers=providersFor(ceremony).toList();
  if(providers.isEmpty){notify('This ceremony is no longer available.');return;}
  final provider=providers.firstWhere((pandit)=>(pandit['free_slots'] as num? ?? 0)>0,orElse:()=>providers.first);
  final result=await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>BookingPage(api:api,pandit:{...provider,'price':object(provider['service_prices'])[ceremony]??provider['price']},ceremony:ceremony!,config:cfg,initial:initial)));
  if(result==true&&mounted){go(1);await load();}
 }
 Future<void> repeatBooking(Json order)async{
  final parts=str(order['address']).split(' | ');
  final ceremony=parts.first.trim();
  if(!serviceNames().contains(ceremony)){notify('This service is no longer offered. Choose a current service.');await book();return;}
  await book(ceremony,{'venue':parts.length>1?parts[1]:'','notes':parts.length>2?parts.skip(2).join(' | '):''});
 }
 Future<void> buy(Json p)async{
  if(!await requireAccount())return;
  final data=await form('Delivery details',[const FieldSpec('address','Delivery address'),const FieldSpec('quantity','Quantity',keyboard:TextInputType.number)],initial:{'quantity':'1'});
  if(data==null||!mounted)return;
  final q=int.tryParse(str(data['quantity']))??0;
  if(q<1||q>(p['stock'] as num)){notify('Choose a quantity that is in stock.');return;}
  final total=(p['price'] as num)*q;
  final result=await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>CheckoutPage(api:api,config:cfg,title:str(p['name']),total:total.toInt(),payload:{'kind':'product','address':data['address'],'items':[{'product_id':p['id'],'qty':q}],'expected_total':total,'notify':false})));
  if(result==true&&mounted){go(1);await load();}
 }
 Future<void> cancelBooking(Json order)async{
  final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Cancel this booking?'),content:Text(stamp(object(order['appointment'])['start'])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Keep booking')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Cancel booking'))]));
  if(yes!=true||!mounted)return;
  if(await run(()async{await api.call('/orders/'+str(order['id'])+'/cancel',body:{});}))await load();
 }
 Future<void> editCustomer()async{
  final d=await form('Edit profile',[const FieldSpec('name','Name'),const FieldSpec('phone','Mobile number',keyboard:TextInputType.phone)],initial:user);
  if(d!=null&&mounted&&await run(()async{await api.call('/customer/profile',body:d);}))await load();
 }
 Future<void> payBalance(Json o)async{
  if(!await requireAccount())return;
  if((o['balance']??0)<=0)return;
  final result=await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>CheckoutPage(api:api,config:cfg,title:'Outstanding balance',total:(o['balance'] as num).toInt(),payload:const {},existingOrder:str(o['id']))));
  if(result==true&&mounted)await load();
 }
 Future<void> regularAvailability()async{
  if(!await requireAccount())return;
  Json rule={};
  if(!await run(()async{rule=object(await api.call('/pandit/availability'));})||!mounted)return;
  final days=<int>{...((rule['days'] as List?)?.whereType<int>()??[0,1,2,3,4,5,6])};
  var opening=(rule['opening'] as num?)?.toInt()??420,closing=(rule['closing'] as num?)?.toInt()??1200;
  String label(int n)=>n==1440?'12:00 AM (next day)':TimeOfDay(hour:n~/60,minute:n%60).format(context);
  final data=await showModalBottomSheet<Json>(context:context,isScrollControlled:true,useSafeArea:true,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>Padding(padding:const EdgeInsets.all(20),child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
   Text('Regular availability',style:Theme.of(ctx).textTheme.titleLarge),
   const Text('Set once. Available times repeat each week. Existing reservations stay unchanged.'),
   Wrap(spacing:8,children:[for(var i=0;i<7;i++)FilterChip(label:Text(['Mon','Tue','Wed','Thu','Fri','Sat','Sun'][i]),selected:days.contains(i),onSelected:(v)=>update((){if(v){days.add(i);}else{days.remove(i);}}))]),
   ListTile(title:const Text('Opening time (IST)'),subtitle:Text(label(opening)),onTap:()async{final t=await showTimePicker(context:ctx,initialTime:TimeOfDay(hour:opening~/60,minute:opening%60));if(t!=null&&ctx.mounted)update(()=>opening=t.hour*60+t.minute);}),
   ListTile(title:const Text('Closing time (IST)'),subtitle:Text(label(closing)),onTap:()async{final t=await showTimePicker(context:ctx,initialTime:TimeOfDay(hour:(closing~/60)%24,minute:closing%60));if(t!=null&&ctx.mounted)update(()=>closing=t.hour*60+t.minute==0?1440:t.hour*60+t.minute);}),
   FilledButton(onPressed:days.isEmpty||closing<=opening?null:()=>Navigator.pop(ctx,{'days':days.toList(),'opening':opening,'closing':closing}),child:const Text('Save regular availability')),
  ])))));
  if(data==null||!mounted)return;
  if(await run(()async{await api.call('/pandit/availability',method:'PUT',body:data);notify('Regular availability saved');}))await load();
 }
 Future<void> addSlot([Json? existing])async{
  if(!await requireAccount()||!mounted)return;
  final now=DateTime.now().toUtc().add(const Duration(hours:5,minutes:30));
  final today=DateTime(now.year,now.month,now.day);
  final prior=existing?['start'];
  final old=prior is num?DateTime.fromMillisecondsSinceEpoch(prior.toInt()*1000,isUtc:true).add(const Duration(hours:5,minutes:30)):null;
  final next=now.add(const Duration(hours:1));
  var date=old!=null&&old.isAfter(now)?DateTime(old.year,old.month,old.day):DateTime(next.year,next.month,next.day);
  var tm=old!=null&&old.isAfter(now)?TimeOfDay(hour:old.hour,minute:old.minute):TimeOfDay(hour:next.hour,minute:0);
  var duration=60;
  final oldEnd=existing?['end'];
  if(prior is num&&oldEnd is num&&[15,30,45,60,90,120,180].contains((oldEnd-prior)~/60))duration=(oldEnd-prior)~/60;
  final data=await showModalBottomSheet<Json>(context:context,isScrollControlled:true,useSafeArea:true,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>Padding(padding:const EdgeInsets.all(20),child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
   Text(existing==null?'Quick availability':'Edit availability',style:Theme.of(ctx).textTheme.titleLarge),
   const Text('Choose date, time and duration (IST).'),
   Wrap(spacing:8,children:[ChoiceChip(label:const Text('Today'),selected:date==today,onSelected:(_)=>update(()=>date=today)),ChoiceChip(label:const Text('Tomorrow'),selected:date==today.add(const Duration(days:1)),onSelected:(_)=>update(()=>date=today.add(const Duration(days:1))))]),
   ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.calendar_today),title:Text(MaterialLocalizations.of(ctx).formatMediumDate(date)),trailing:const Icon(Icons.edit),onTap:()async{final d=await showDatePicker(context:ctx,initialDate:date,firstDate:today,lastDate:today.add(const Duration(days:365)));if(d!=null&&ctx.mounted)update(()=>date=d);}),
   ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.schedule),title:Text(tm.format(ctx)),trailing:const Icon(Icons.edit),onTap:()async{final t=await showTimePicker(context:ctx,initialTime:tm);if(t!=null&&ctx.mounted)update(()=>tm=t);}),
   Wrap(spacing:8,children:[for(final n in [15,30,45,60,90,120,180])ChoiceChip(label:Text('$n min'),selected:duration==n,onSelected:(_)=>update(()=>duration=n))]),
   const SizedBox(height:16),
   FilledButton(onPressed:(){final start=DateTime(date.year,date.month,date.day,tm.hour,tm.minute);final current=DateTime.now().toUtc().add(const Duration(hours:5,minutes:30));if(!start.isAfter(DateTime(current.year,current.month,current.day,current.hour,current.minute))){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Choose a future time.')));return;}Navigator.pop(ctx,{'start':start.toIso8601String(),'duration':duration});},child:const Text('Save availability')),
  ])))));
  if(data==null||!mounted)return;
  final ok=await run(()async{await api.call(calendarPath+'/slots'+(existing==null?'':'/'+str(existing['id'])),method:existing==null?'POST':'PUT',body:data);notify('Availability saved (IST)');});
  if(ok)await load();
 }
 Future<void> editProduct([Json? p])async{
  if(!await requireAccount())return;
  final initial=<String,dynamic>{...?p,if(p!=null)'price':(p['price'] as num)~/100};
  final d=await form(p==null?'Add product':'Edit product',[
   const FieldSpec('name','Product name'),const FieldSpec('description','Description'),const FieldSpec('contents','Contents'),const FieldSpec('price','Price (whole rupees)',keyboard:TextInputType.number),const FieldSpec('stock','Stock quantity',keyboard:TextInputType.number),
  ],initial:initial,button:'Save product');
  if(d==null||!mounted)return;
  final ok=await run(()async{
   final change=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Product image'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Keep current image')),TextButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Choose image'))]));
   if(change==null)return;
   String? image;
   if(change){
    final file=await ImagePicker().pickImage(source:ImageSource.gallery,maxWidth:960,maxHeight:960,imageQuality:82);
    if(file==null)return;
    if(await file.length()>2000000)throw Exception('Choose an image under 2 MB.');
    image=base64Encode(await file.readAsBytes());
   }
   await api.call('/admin/products',body:{...d,if(image!=null)'image':image,if(p!=null)'id':p['id'],'art':p?['art']??'puja','active':true});});
  if(ok)await load();
 }
 Future<void> editProfile()async{
  if(!await requireAccount())return;
  try{
   final p=object(await api.call(calendarPath+'/profile'));if(!mounted)return;
   final d=await form('Business profile',[const FieldSpec('name','Display name'),const FieldSpec('city','Service area'),const FieldSpec('specialty','Ceremonies (separated by commas)'),const FieldSpec('bio','About your services'),const FieldSpec('price','Base appointment fee (rupees)'),const FieldSpec('phone','Contact phone'),const FieldSpec('public_call','Show contact phone (yes/no)')],initial:{...p,'public_call':p['public_call']==1||p['public_call']==true?'yes':'no','price':(p['price'] as num)~/100},button:'Save profile');
   if(d==null||!mounted)return;
   final setting=str(d['public_call']).trim().toLowerCase();
   if(!['yes','no'].contains(setting)){notify('Enter yes or no for contact visibility.');return;}
   final ok=await run(()async{await api.call(calendarPath+'/profile',body:{...d,'public_call':setting=='yes'});});
   if(ok)await load();
  }catch(e){notify(e.toString());}
 }
 Future<void> editPrices()async{
  if(!await requireAccount())return;
  try{
   final fees=object(await api.call('/pandit/prices'));
   if(!mounted)return;
   if(fees.isEmpty){notify('Add ceremonies to your business profile first.');return;}
   final result=await form('Puja pricing',[for(final name in fees.keys)FieldSpec(name,name+' (rupees)',keyboard:TextInputType.number)],initial:{for(final e in fees.entries)e.key:(e.value as num)~/100},button:'Save prices');
   if(result!=null&&mounted&&await run(()async{await api.call('/pandit/prices',method:'PUT',body:result);}))await load();
  }catch(e){notify(e.toString());}
 }
 Future<void> paymentSettings()async{
  if(!await requireAccount())return;
  try{
   final p=object(await api.call('/admin/payment-settings'));if(!mounted)return;
   final d=await Navigator.push<Json>(context,MaterialPageRoute(builder:(_)=>PaymentSettingsPage(initial:p)));
   if(d==null||!mounted)return;
   final ok=await run(()async{await api.call('/admin/payment-settings',body:d);});
   if(ok){notify('Payment settings saved. Direct UPI requires bank verification.');await load();}
  }catch(e){notify(e.toString());}
 }
 Future<void> reviewManual(Json p,bool approve)async{
  if(!await requireAccount()||!mounted)return;
  final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(approve?'Confirm bank receipt':'Reject payment'),content:Text(approve?'Confirm that your bank actually received '+money(p['amount'])+' with reference '+str(p['reference'])+'. A screenshot or reference alone is not proof.':'Reject this submitted reference? Check the bank first.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(approve?'Bank receipt verified':'Reject'))]));
  if(confirmed!=true||!mounted)return;
  final ok=await run(()async{await api.call('/admin/payments/'+Uri.encodeComponent(str(p['id']))+'/review',body:{'approve':approve,'bank_verified':approve});});
  if(ok)await load();
 }
 Future<void> startChat()async{
  if(!await requireAccount())return;
  if(pandits.isEmpty){notify('No registered Pandit available.');return;}
  try{final r=object(await api.call('/chat/start',body:{'pandit_id':pandits.first['id']}));if(!mounted)return;await openChat({'id':r['id'],'name':ownerName});await load();}
  catch(e){notify(e.toString());}
 }
 Future<void> openChat(Json c)async{
  if(!await requireAccount())return;
  await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>ChatPage(api:api,chat:c)));
  if(mounted)await load();
 }
 Future<void> callOwner()async{
  if(!await requireAccount()||!mounted)return;
  if(preview||pandits.isEmpty){notify('Live calling is unavailable. Link your Pandit first.');return;}
  try{final c=object(await api.call('/chat/start',body:{'pandit_id':pandits.first['id']}));if(mounted)await VedoraCall.open(context,api:api,chatId:str(c['id']),name:ownerName,video:false);}catch(e){if(mounted)notify(e.toString());}
 }
 bool checkingCalls=false;
 Future<void> checkIncomingCalls()async{
  if(disposed||!mounted||!signedIn||preview||checkingCalls||VedoraCall.active||WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed)return;
  final lock=AppLock.of(context);if(!lock.ready||lock.locked||lock.covered)return;
  checkingCalls=true;
  try{final calls=records(await api.call('/calls/incoming'));if(!mounted||!signedIn||VedoraCall.active||calls.isEmpty||lock.locked||lock.covered||WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed)return;
   final c=calls.first;unawaited(VedoraCall.open(context,api:api,chatId:str(c['chat_id']),name:str(c['name'],'Vedora contact'),video:c['video']==1||c['video']==true,incomingId:str(c['id'])));
  }catch(_){}finally{checkingCalls=false;}
 }
 Future<void> checkUpdate()async{
  try{
   const installedBuild=int.fromEnvironment('VEDORA_BUILD_CODE',defaultValue:14);
   final audience=ownerApp?'pandit':'customer';
   Json v={};
   try{v=object(await api.call('/app-version?audience='+audience).timeout(const Duration(seconds:8)));}catch(_){}
   if(v['native_version_code'] is! num||str(v['store_url']).isEmpty){
    final response=await http.get(Uri.https('api.github.com','/repos/AMANMISHRA1511/vendora/releases',{'per_page':'30'}),headers:{'Accept':'application/vnd.github+json'}).timeout(const Duration(seconds:12));
    if(response.statusCode!=200)throw StateError('Release lookup unavailable');
    var best=0;
    for(final release in records(jsonDecode(response.body))){
     if(release['draft']!=false||release['prerelease']!=false)continue;
     final tag=str(release['tag_name']);
     final match=RegExp(r'^production-[0-9a-f]{12}-v([0-9]+)$').firstMatch(tag);
     if(match==null)continue;
     final code=int.tryParse(match.group(1)!)??0;
     final assets=records(release['assets']).where((a)=>a['state']=='uploaded'&&a['size'] is num&&(a['size'] as num)>0).map((a)=>str(a['name'])).toSet();
     if(code<=best||!assets.containsAll(['Vedora-customer-release.apk','Vedora-pandit-release.apk','Vedora-customer-release.apk.sha256','Vedora-pandit-release.apk.sha256']))continue;
     best=code;
     v={'native_version_code':code,'store_url':'https://github.com/AMANMISHRA1511/vendora/releases/download/'+tag+'/Vedora-'+audience+'-release.apk'};
    }
   }
   final u=Uri.tryParse(str(v['store_url']));
   final trusted=u!=null&&u.scheme=='https'&&u.userInfo.isEmpty&&(u.host=='uptodown.com'||u.host.endsWith('.uptodown.com')||u.host=='play.google.com'||(u.host=='github.com'&&RegExp(r'^/AMANMISHRA1511/vendora/releases/download/production-[0-9a-f]{12}-v[0-9]+/Vedora-(customer|pandit)-release\.apk$').hasMatch(u.path)&&u.path.endsWith('/Vedora-'+audience+'-release.apk')));
   if(v['native_version_code'] is num&&v['native_version_code']>installedBuild&&trusted){
    if(!mounted)return;
    final accept=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Update available'),content:const Text('A newer verified production APK is available. Download and install it to keep your existing app up to date.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Later')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Update now'))]));
    if(accept==true&&!await launchUrl(u,mode:LaunchMode.externalApplication))notify('Could not open the download.');
   }else if(v['native_version_code'] is num&&trusted){notify('You are up to date.');}
   else{notify('No verified release information available. Please try again.');}
  }catch(e){notify('Could not check for updates. Please check your connection and retry.');}
 }

 List<Widget> customerHome(){
  final names=serviceNames();
  return [
   DevotionalHero(admin:false,name:ownerName,action:()=>book()),
   const SizedBox(height:11),
   Row(children:[QuickTile('Book puja',Icons.calendar_today,()=>book()),QuickTile('Puja essentials',Icons.card_giftcard,()=>go(2)),QuickTile('Chat with Pandit',Icons.headset_mic_outlined,()=>go(3)),QuickTile('Call now',Icons.call_outlined,callOwner)]),
   SectionTitle('Puja services',action:'View all',onTap:()=>book()),
   if(loaded&&names.isEmpty)const EmptyPanel('No services have been published yet.'),
   if(names.isNotEmpty)SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[for(final n in names)SizedBox(width:158,child:PhotoCard(name:n,description:'Personal ceremony appointment',price:money(object(providersFor(n).first['service_prices'])[n]??providersFor(n).first['price']),art:serviceArt(n),button:'Book now',action:()=>book(n)))])),
   const SizedBox(height:15),ShopBanner(onTap:()=>go(2)),
   SectionTitle('Puja essentials',action:'View all',onTap:()=>go(2)),
   if(loaded&&products.isEmpty)const EmptyPanel('No products have been published yet.'),
   for(final p in products.take(3))productTile(p),
  ];
 }
 List<Widget> ownerHome(){
  final today=DateTime.now().toUtc().add(const Duration(hours:5,minutes:30)).toIso8601String().substring(0,10);
  final todays=orders.where((o)=>o['kind']=='appointment'&&day(o['start'])==today).toList();
  return [
   DevotionalHero(admin:true,name:signedIn?str(user['name'],'Pandit Ji'):'Pandit Ji',action:addSlot),
   const SizedBox(height:10),
   if(!signedIn)const EmptyPanel('Sign in or create your Pandit account to manage appointments.',icon:Icons.lock_outline),
   Row(children:[MetricCard('Today’s appointments',signedIn?todays.length.toString():'—',Icons.calendar_month,const Color(0xffffecd0)),MetricCard('Verified earnings · all time',signedIn?money(metrics['paid']):'—',Icons.payments_outlined,const Color(0xffffe3b5))]),
   Row(children:[MetricCard('Confirmed bookings',signedIn?str(metrics['bookings'],'0'):'—',Icons.event_available,const Color(0xfff4eefb)),MetricCard('Customers',signedIn?customers.length.toString():'—',Icons.people_outline,const Color(0xffedf7ed))]),
   const SectionTitle('Quick actions'),
   if(signedIn&&!preview)FilledButton.icon(onPressed:()=>scheduleSeries(),icon:const Icon(Icons.event_available),label:const Text('Book customer appointment')),
   Row(children:[QuickTile('Availability',Icons.event_available,addSlot),QuickTile('Products',Icons.inventory_2_outlined,()=>go(2)),QuickTile('Bookings',Icons.calendar_today,()=>go(1)),QuickTile('Settings',Icons.settings_outlined,()=>go(4))]),
   if(signedIn)...[
   SectionTitle('UPI payment reviews',action:'Settings',onTap:paymentSettings),
   if(records(admin['manual_payments']).isEmpty)const EmptyPanel('No submitted UPI payments.'),
   for(final p in records(admin['manual_payments']))Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(str(p['customer'])+' · '+money(p['amount'])),SelectableText('UTR: '+str(p['reference'])),Text('Status: '+str(p['status'])),
    if(['review','expired'].contains(p['status']))Wrap(spacing:8,children:[FilledButton(onPressed:()=>reviewManual(p,true),child:const Text('Verify receipt')),OutlinedButton(onPressed:()=>reviewManual(p,false),child:const Text('Reject'))])
   ]))),
   ],
   const SectionTitle('Appointment calendar'),
   Card(color:Colors.white,child:CalendarDatePicker(initialDate:DateTime.now(),firstDate:DateTime.now().subtract(const Duration(days:365)),lastDate:DateTime.now().add(const Duration(days:365)),onDateChanged:(d){final key=d.toIso8601String().substring(0,10);notify(slots.where((s)=>day(s['start'])==key).length.toString()+' scheduled slots');})),
   SectionTitle('Today’s bookings',action:'View all',onTap:()=>go(1)),
   if(todays.isEmpty)const EmptyPanel('No appointments to display.'),
   for(final o in todays)orderTile(o),
   SectionTitle('Recent customers',action:'View all',onTap:()=>go(3)),
   if(customers.isEmpty)const EmptyPanel('No customer records to display.'),
   for(final u in customers.take(3))ListTile(leading:const CircleAvatar(child:Icon(Icons.person_outline)),title:Text(str(u['name'])),subtitle:Text(str(u['email']))),
  ];
 }
 Widget productTile(Json p)=>Card(color:Colors.white,child:ListTile(leading:ClipRRect(borderRadius:BorderRadius.circular(8),child:p['image']!=null?Image.memory(base64Decode(str(p['image'])),width:62,height:62,fit:BoxFit.cover):Image.asset(photoAsset(p['art']),width:62,height:62,fit:BoxFit.cover)),title:Text(str(p['name'])),subtitle:Text(money(p['price'])+' · '+str(p['stock'])+' in stock'),trailing:TextButton(onPressed:ownerApp?()=>editProduct(p):(p['stock'] is num&&p['stock']>0?()=>buy(p):null),child:Text(ownerApp?'Edit':'Order'))));
 Future<void> scheduleSeries({bool manage=false})async{
  if(!await requireAccount()||!mounted)return;
  if(preview){notify('Live appointments are unavailable in this build.');return;}
  try{
   final fees=ownerApp?object(await api.call('/pandit/prices')):object(pandits.isEmpty?null:pandits.first['service_prices']);
   final names=ownerApp?fees.keys.toList():serviceNames();
   if(!mounted)return;
   if(!manage&&(names.isEmpty||(ownerApp&&customers.isEmpty))){notify('Publish services and link a customer first.');return;}
   final changed=await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>SeriesPage(api:api,customers:customers,names:names,fees:fees,provider:pandits.isEmpty?'':str(pandits.first['id']),manage:manage)));
   if(changed==true&&mounted)await load();
  }catch(e){if(mounted)notify(e.toString());}
 }
 List<Widget> pages(){
  if(tab==0)return ownerApp?ownerHome():customerHome();
  if(tab==1)return [
   SectionTitle(ownerApp?'Bookings & availability':'My bookings'),
   if(ownerApp)...[FilledButton.icon(onPressed:regularAvailability,icon:const Icon(Icons.event_repeat),label:const Text('Regular availability')),OutlinedButton.icon(onPressed:()=>addSlot(),icon:const Icon(Icons.add),label:const Text('Add individual slot'))],
   if(signedIn&&!preview)...[FilledButton.icon(onPressed:()=>scheduleSeries(),icon:const Icon(Icons.event_repeat),label:Text(ownerApp?'Book customer appointment':'Book recurring appointment')),OutlinedButton.icon(onPressed:()=>scheduleSeries(manage:true),icon:const Icon(Icons.calendar_month),label:const Text('Manage booking series'))],
   if(!signedIn)const EmptyPanel('Sign in to view your bookings.'),
   if(signedIn&&orders.isEmpty)const EmptyPanel('No bookings yet.'),
   for(final o in orders)...[orderTile(o,trailing:!ownerApp&&o['balance'] is num&&o['balance']>0&&['confirmed','pending'].contains(o['status'])?TextButton(onPressed:()=>payBalance(o),child:const Text('Pay balance')):null),if(!ownerApp&&o['kind']=='appointment')Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:()=>repeatBooking(o),icon:const Icon(Icons.repeat),label:const Text('Book again')))],
   if(!ownerApp)for(final o in orders.where((item)=>item['can_cancel']==true))TextButton(onPressed:()=>cancelBooking(o),child:Text('Cancel '+stamp(object(o['appointment'])['start'])+' booking')),
   if(ownerApp)...[const SectionTitle('Availability'),if(slots.isEmpty)const EmptyPanel('No appointment slots have been added.'),for(final s in slots)Card(child:ListTile(title:Text(stamp(s['start'])),subtitle:Text(s['reserved_by']==null?'Available':'Reserved'),onTap:s['reserved_by']==null?()=>addSlot(s):null,trailing:s['reserved_by']==null?IconButton(icon:const Icon(Icons.delete_outline),onPressed:()async{if(!allowLive())return;final ok=await run(()async{await api.call(calendarPath+'/slots/'+Uri.encodeComponent(str(s['id'])),method:'DELETE');});if(ok)await load();}):null))]
  ];
  if(tab==2){
   final ps=ownerApp?records(admin['products']):products;
   return [if(ownerApp&&signedIn)...[SectionTitle('Puja services',action:'Edit services',onTap:editProfile),if(str(object(admin['profile'])['specialty']).trim().isEmpty)const EmptyPanel('Add ceremony names and an appointment fee to allow customers to book.'),FilledButton.icon(onPressed:editProfile,icon:const Icon(Icons.edit_outlined),label:const Text('Manage puja services')),OutlinedButton(onPressed:editPrices,child:const Text('Manage puja prices'))],const SectionTitle('Puja essentials'),if(ownerApp&&signedIn)FilledButton.icon(onPressed:()=>editProduct(),icon:const Icon(Icons.add),label:const Text('Add product')),if(ps.isEmpty)const EmptyPanel('No products have been published.'),for(final p in ps)productTile(p)];
  }
  if(tab==3)return [
   if(ownerApp)...[const SectionTitle('Customers'),if(customers.isEmpty)const EmptyPanel('No customers yet.'),for(final u in customers)Card(child:ListTile(title:Text(str(u['name'])),subtitle:Text(str(u['email']))))],
   const SectionTitle('Messages'),if(!ownerApp)FilledButton(onPressed:startChat,child:const Text('Start conversation')),
   if(chats.isEmpty)const EmptyPanel('No conversations yet.'),
   for(final c in chats)Card(child:ListTile(leading:const Icon(Icons.chat_bubble_outline),title:Text(str(c['name'])),subtitle:Text(str(c['latest'],'No messages yet')),onTap:()=>openChat(c))),
  ];
  return [
   SectionTitle(ownerApp?'Account & settings':'My account'),
   if(!signedIn)...[FilledButton(onPressed:()=>auth(false),child:const Text('Sign in')),OutlinedButton(onPressed:()=>auth(true),child:Text('Create account'))]
   else...[Card(child:ListTile(leading:const CircleAvatar(child:Icon(Icons.person_outline)),title:Text(str(user['name'])),subtitle:Text(str(user['email'])))),
    if(!ownerApp&&!preview)ListTile(title:const Text('Edit profile'),onTap:editCustomer),
    if(ownerApp)ListTile(title:const Text('Your Pandit code'),subtitle:SelectableText(str(user['pandit_code'],str(user['id']))),trailing:IconButton(tooltip:'Copy Pandit code',icon:const Icon(Icons.copy),onPressed:()async{await Clipboard.setData(ClipboardData(text:str(user['pandit_code'],str(user['id']))));if(mounted)notify('Pandit code copied');})),
    if(!ownerApp&&object(user['pandit']).isEmpty)OutlinedButton(onPressed:choosePandit,child:const Text('Link your Pandit')),
    if(!ownerApp&&object(user['pandit']).isNotEmpty)ListTile(title:const Text('My Pandit'),subtitle:Text(str(object(user['pandit'])['name']))),
    if(ownerApp)...[
    ListTile(leading:const Icon(Icons.edit_outlined),title:const Text('Business profile'),onTap:editProfile),
    ListTile(leading:const Icon(Icons.currency_rupee),title:const Text('Puja pricing'),onTap:editPrices),
    ListTile(leading:const Icon(Icons.account_balance_wallet_outlined),title:const Text('Payment settings'),onTap:paymentSettings),
   ],OutlinedButton(onPressed:logout,child:const Text('Sign out'))],
   if(signedIn)ListTile(
    leading:const Icon(Icons.notifications_active_outlined),
    title:const Text('Background push notifications'),
    subtitle:Text(!canEnablePush(cfg,str(user['id']),push.initialized)?'Firebase setup pending · live inbox still works':push.enabled?'Enabled on this device':'Enable free booking, payment and chat alerts'),
    trailing:Switch(value:push.enabled,onChanged:busy||!canEnablePush(cfg,str(user['id']),push.initialized)?null:(value)async{
     if(value){final ok=await push.enable(cfg,str(user['id']));if(mounted)notify(ok?'Push notifications enabled':'Push registration or permission unavailable');}
     else{await push.disable();if(mounted)notify('Background push disabled');}
     if(mounted)setState((){});
    }),
   ),
   if(signedIn&&push.enabled)OutlinedButton.icon(onPressed:busy?null:()async{try{await push.test();if(mounted)notify('Test notification queued. Check your phone notification bar.');}catch(e){if(mounted)notify(e.toString().replaceFirst('Exception: ',''));}},icon:const Icon(Icons.notifications_active_outlined),label:const Text('Send test notification')),
   ListTile(leading:const Icon(Icons.lock_outline),title:const Text('App lock'),subtitle:const Text('App PIN, fingerprint, Face ID and auto-lock'),onTap:()async{final lock=AppLock.of(context);await lock.configure(context);}),
   ListTile(leading:const Icon(Icons.privacy_tip_outlined),title:const Text('Privacy policy'),onTap:()async{try{if(!await launchUrl(Uri.parse(origin+'/static/privacy.html')))notify('Could not open privacy policy.');}catch(_){notify('Could not open privacy policy.');}}),
   ListTile(leading:const Icon(Icons.system_update_alt),title:const Text('Check app updates'),onTap:checkUpdate),
   ListTile(leading:const Icon(Icons.info_outline),title:const Text('About Vedora'),onTap:()=>showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('About Vedora'),content:SingleChildScrollView(child:FutureBuilder<String>(future:DefaultAssetBundle.of(ctx).loadString('assets/photos/CREDITS.txt'),builder:(ctx,s)=>SelectableText(s.data??'Loading image licenses…'))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]))),
  ];
 }
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(backgroundColor:ownerApp?brown:ivory,foregroundColor:ownerApp?Colors.white:maroon,leading:IconButton(icon:const Icon(Icons.menu),onPressed:()=>go(4)),title:Row(children:[const Icon(Icons.local_florist,color:Color(0xffdc942c),size:31),const SizedBox(width:8),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('Vedora',style:TextStyle(color:ownerApp?Colors.white:maroon,fontFamily:'serif',fontWeight:FontWeight.bold,fontSize:24)),Text(ownerApp?'Pandit Ji Admin':ownerName,overflow:TextOverflow.ellipsis,style:TextStyle(color:ownerApp?Colors.white70:brown,fontSize:11))]))]),actions:[IconButton(tooltip:'Notifications',onPressed:openNotifications,icon:Badge(isLabelVisible:unread>0,label:Text(unread.toString()),child:const Icon(Icons.notifications_none))),IconButton(tooltip:'Account',icon:const Icon(Icons.person_outline),onPressed:()=>go(4))]),
  body:RefreshIndicator(onRefresh:load,child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(12),children:[
   if(loaded&&preview)Padding(padding:const EdgeInsets.symmetric(vertical:6),child:Text(accountMode?'Account registration open · Bookings pending':'Read-only preview · Production activation pending',style:const TextStyle(fontSize:11,color:maroon))),
   if(loaded&&error.isNotEmpty)EmptyPanel(error,icon:Icons.error_outline),
   ...pages(),
  ])),
  bottomNavigationBar:NavigationBar(backgroundColor:ownerApp?brown:ivory,indicatorColor:const Color(0xffffe1b0),labelTextStyle:WidgetStateProperty.all(TextStyle(fontSize:10,color:ownerApp?Colors.white:maroon)),selectedIndex:tab,onDestinationSelected:go,destinations:[
   NavigationDestination(icon:Icon(Icons.home_outlined,color:ownerApp?Colors.white:maroon),label:ownerApp?'Dashboard':'Home'),
   NavigationDestination(icon:Icon(Icons.calendar_month,color:ownerApp?Colors.white:maroon),label:'Bookings'),
   NavigationDestination(icon:Icon(Icons.inventory_2_outlined,color:ownerApp?Colors.white:maroon),label:ownerApp?'Services':'Products'),
   NavigationDestination(icon:Icon(ownerApp?Icons.people_outline:Icons.chat_bubble_outline,color:ownerApp?Colors.white:maroon),label:ownerApp?'Customers':'Chat'),
   NavigationDestination(icon:Icon(Icons.person_outline,color:ownerApp?Colors.white:maroon),label:ownerApp?'Settings':'Account'),
  ]));
}

class ChatPage extends StatefulWidget{
 final Api api;final Json chat;
 const ChatPage({super.key,required this.api,required this.chat});
 @override State<ChatPage> createState()=>_ChatPageState();
}
class _ChatPageState extends State<ChatPage>{
 final controller=TextEditingController();List<Json> messages=[];String error='';bool sending=false,loading=false,disposed=false;late final LiveFeed feed;
 String get path=>'/chats/'+Uri.encodeComponent(str(widget.chat['id']));
 @override void initState(){super.initState();feed=LiveFeed(widget.api,refresh,(_){ });refresh();feed.start();}
 @override void dispose(){disposed=true;feed.stop();controller.dispose();super.dispose();}
 Future<void> refresh()async{if(loading||disposed)return;loading=true;try{final r=records(await widget.api.call(path));if(mounted)setState(()=>messages=r);}catch(e){if(mounted)setState(()=>error=e.toString());}finally{loading=false;}}
 Future<void> send()async{if(sending||controller.text.trim().isEmpty)return;setState(()=>sending=true);try{await widget.api.call(path,body:{'body':controller.text.trim()});controller.clear();await refresh();}catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>sending=false);}}
 Future<void> edit(Json m)async{final c=TextEditingController(text:str(m['body']));final value=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Edit message'),content:TextField(controller:c,maxLength:2000),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const Text('Save'))]));c.dispose();if(value==null||value.isEmpty||!mounted)return;try{await widget.api.call(path+'/messages/'+Uri.encodeComponent(str(m['id'])),method:'PUT',body:{'body':value});await refresh();}catch(e){if(mounted)setState(()=>error=e.toString());}}
 Future<void> upload(String name,Uint8List bytes)async{
  if(sending||!mounted)return;
  if(bytes.isEmpty||bytes.length>5*1024*1024){setState(()=>error='Choose a file under 5 MB.');return;}
  setState((){sending=true;error='';});
  try{await widget.api.call(path+'/attachments',body:{'filename':name,'content':base64Encode(bytes)});await refresh();}
  catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>sending=false);}
 }
 Future<void> attach()async{
  if(sending)return;
  try{
   final choice=await showModalBottomSheet<String>(context:context,builder:(ctx)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[
    ListTile(leading:const Icon(Icons.photo_library),title:const Text('Gallery'),onTap:()=>Navigator.pop(ctx,'gallery')),
    ListTile(leading:const Icon(Icons.camera_alt),title:const Text('Camera'),onTap:()=>Navigator.pop(ctx,'camera')),
    ListTile(leading:const Icon(Icons.attach_file),title:const Text('Image or PDF file'),onTap:()=>Navigator.pop(ctx,'file')),
   ])));
   if(choice==null||!mounted)return;
   if(choice=='file'){final r=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['pdf','png','jpg','jpeg','m4a'],withData:true);if(r==null)return;final f=r.files.single;if(f.bytes==null)throw StateError('File could not be read.');await upload(f.name,f.bytes!);}
   else{final f=await ImagePicker().pickImage(source:choice=='camera'?ImageSource.camera:ImageSource.gallery,imageQuality:85,maxWidth:1800);if(f!=null)await upload(f.name,await f.readAsBytes());}
  }catch(e){if(mounted)setState(()=>error=e.toString());}
 }
 Future<void> voice()async{
  if(sending)return;
  final bytes=await showDialog<Uint8List>(context:context,builder:(_)=>const VoiceComposer());
  if(bytes!=null&&mounted)await upload('voice-'+DateTime.now().millisecondsSinceEpoch.toString()+'.m4a',bytes);
 }
 Future<void> openAttachment(Json m)async{
  try{final data=object(await widget.api.call(path+'/attachments/'+Uri.encodeComponent(str(m['id']))));final bytes=base64Decode(str(data['content']));if(mounted)await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>AttachmentViewer(bytes:bytes,name:str(data['filename'],'attachment'),mime:str(data['mime']))));}
  catch(e){if(mounted)setState(()=>error=e.toString());}
 }
 Future<void> call(bool video)=>VedoraCall.open(context,api:widget.api,chatId:str(widget.chat['id']),name:str(widget.chat['name'],'Vedora contact'),video:video);
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(str(widget.chat['name'],'Conversation')),actions:[IconButton(tooltip:'Voice call',onPressed:()=>call(false),icon:const Icon(Icons.call)),IconButton(tooltip:'Video call',onPressed:()=>call(true),icon:const Icon(Icons.videocam))]),body:SafeArea(child:Column(children:[if(error.isNotEmpty)Text(error),Expanded(child:ListView(padding:const EdgeInsets.all(12),children:[if(messages.isEmpty)const EmptyPanel('No messages yet.'),for(final m in messages)Align(alignment:m['mine']==true||m['mine']==1?Alignment.centerRight:Alignment.centerLeft,child:Card(color:m['mine']==true||m['mine']==1?const Color(0xffffe4bc):Colors.white,child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(str(m['body'])),if(m['filename']!=null)TextButton.icon(onPressed:()=>openAttachment(m),icon:const Icon(Icons.download),label:Text(m['mime']=='audio/mp4'?'Play voice message':'Preview / save')),if((m['mine']==true||m['mine']==1)&&m['filename']==null)TextButton(onPressed:()=>edit(m),child:const Text('Edit')),Text(stamp(m['created'])+(m['edited_at']!=null?' · Edited':''),style:const TextStyle(fontSize:10))]))))])),Padding(padding:const EdgeInsets.all(10),child:Row(children:[IconButton(tooltip:'Attach file',onPressed:sending?null:attach,icon:const Icon(Icons.attach_file)),Expanded(child:TextField(controller:controller,maxLength:2000,decoration:const InputDecoration(hintText:'Write a message'))),IconButton(tooltip:'Voice message',onPressed:sending?null:voice,icon:const Icon(Icons.mic)),IconButton(onPressed:sending?null:send,icon:const Icon(Icons.send))]))])));
}

class SeriesPage extends StatefulWidget{
 final Api api;final List<Json> customers;final List<String> names;final Json fees;final String provider;final bool manage;
 const SeriesPage({super.key,required this.api,required this.customers,required this.names,required this.fees,required this.provider,required this.manage});
 @override State<SeriesPage> createState()=>_SeriesPageState();
}
class _SeriesPageState extends State<SeriesPage>{
 final venue=TextEditingController(),notes=TextEditingController();
 late String customer,ceremony,frequency;
 int duration=60,count=7;
 DateTime? selected;
 List<Json> free=[],series=[];
 bool busy=false,loading=false,changed=false;
 String error='';
 static const frequencies={'once':'One appointment','daily':'Every day','alternate':'Alternate days','weekly':'Every week','monthly':'Every month'};
 @override void initState(){super.initState();customer=widget.customers.isEmpty?'':str(widget.customers.first['id']);ceremony=widget.names.isEmpty?'':widget.names.first;frequency=ownerApp?'once':'daily';if(widget.manage){loadSeries();}else if(!ownerApp){loadSlots();}}
 @override void dispose(){venue.dispose();notes.dispose();super.dispose();}
 Future<void> loadSeries()async{
  setState(()=>loading=true);
  try{final data=records(await widget.api.call('/appointment-series'));if(mounted)setState(()=>series=data);}catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>loading=false);}
 }
 Future<void> loadSlots()async{
  final d=duration;
  setState((){loading=true;selected=null;free=[];error='';});
  try{final data=records(await widget.api.call('/pandits/'+Uri.encodeComponent(widget.provider)+'/slots?duration=$d'));if(mounted&&d==duration)setState(()=>free=data.where((s)=>s['start'] is num&&s['end'] is num&&((s['end'] as num)-(s['start'] as num))==d*60).toList());}catch(e){if(mounted&&d==duration)setState(()=>error=e.toString());}finally{if(mounted&&d==duration)setState(()=>loading=false);}
 }
 Future<void> pickStart()async{
  final now=DateTime.now().toUtc().add(const Duration(hours:5,minutes:30));
  final today=DateTime(now.year,now.month,now.day);
  final date=await showDatePicker(context:context,initialDate:today,firstDate:today,lastDate:today.add(const Duration(days:365)));
  if(date==null||!mounted)return;
  final tm=await showTimePicker(context:context,initialTime:TimeOfDay(hour:now.hour,minute:now.minute));
  if(tm==null||!mounted)return;
  setState(()=>selected=DateTime.utc(date.year,date.month,date.day,tm.hour,tm.minute).subtract(const Duration(hours:5,minutes:30)));
 }
 Future<void> submit()async{
  if(busy||selected==null||venue.text.trim().length<10||ceremony.isEmpty){setState(()=>error='Choose service, time and complete address.');return;}
  if(!selected!.isAfter(DateTime.now())){setState(()=>error='Choose a future time.');return;}
  final n=frequency=='once'?1:count;
  final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Confirm appointments'),content:Text('$n appointment(s), $ceremony. Fee per appointment: '+money(widget.fees[ceremony])+'. Bookings are unpaid (pay later). All dates must be available.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm'))]));
  if(accepted!=true||!mounted)return;
  setState((){busy=true;error='';});
  try{
   final result=object(await widget.api.call('/appointment-series',body:{'customer_id':customer,'ceremony':ceremony,'start':selected!.toUtc().toIso8601String(),'duration':duration,'frequency':frequency,'count':n,'venue':venue.text.trim(),'notes':notes.text.trim(),'expected_unit_total':widget.fees[ceremony]}));
   if(mounted){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(str(result['count'])+' appointments confirmed; payment due.')));Navigator.pop(context,true);}
  }catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> cancel(Json item)async{
  final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Cancel booking series?'),content:const Text('Only eligible future unpaid appointments are cancelled. Paid bookings and appointments within the notice period are retained.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Keep')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Cancel eligible appointments'))]));
  if(accepted!=true||!mounted)return;
  setState(()=>busy=true);
  try{final result=object(await widget.api.call('/appointment-series/'+Uri.encodeComponent(str(item['id']))+'/cancel',body:{}));if(mounted){changed=true;ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Cancelled: '+str(result['cancelled'])+' · Retained: '+str(result['retained']))));await loadSeries();}}catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.manage?'Booking series':ownerApp?'Book customer':'Recurring appointment'),leading:IconButton(icon:const Icon(Icons.arrow_back),onPressed:()=>Navigator.pop(context,changed))),body:SafeArea(child:ListView(padding:const EdgeInsets.fromLTRB(20,20,20,32),children:[
  if(error.isNotEmpty)Text(error,style:TextStyle(color:Theme.of(context).colorScheme.error)),
  if(loading)const LinearProgressIndicator(),
  if(widget.manage)...[
   if(series.isEmpty&&!loading)const EmptyPanel('No booking series.'),
   for(final item in series)Card(child:ListTile(title:Text(frequencies[item['frequency']]??str(item['frequency'])),subtitle:Text(str(item['customer'])+' · '+str(item['remaining'])+' confirmed'),trailing:TextButton(onPressed:busy||item['remaining']==0?null:()=>cancel(item),child:const Text('Cancel series')))),
   OutlinedButton(onPressed:busy?null:loadSeries,child:const Text('Refresh')),
  ]else...[
   Text('Service details',style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700)),
   if(ownerApp)const SizedBox(height:18),
   if(ownerApp)DropdownButtonFormField<String>(isExpanded:true,initialValue:customer,decoration:const InputDecoration(labelText:'Customer',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),items:widget.customers.map((u)=>DropdownMenuItem(value:str(u['id']),child:Text(str(u['name'])))).toList(),onChanged:busy?null:(v)=>setState(()=>customer=v??customer)),
   const SizedBox(height:18),
   DropdownButtonFormField<String>(isExpanded:true,initialValue:ceremony,decoration:const InputDecoration(labelText:'Puja service',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),items:widget.names.map((n)=>DropdownMenuItem(value:n,child:Text(n))).toList(),onChanged:busy?null:(v)=>setState(()=>ceremony=v??ceremony)),
   const SizedBox(height:18),
   DropdownButtonFormField<int>(isExpanded:true,initialValue:duration,decoration:const InputDecoration(labelText:'Duration',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),items:[for(final d in [15,30,45,60,90,120,180])DropdownMenuItem(value:d,child:Text('$d minutes'))],onChanged:busy?null:(v){setState(()=>duration=v??60);if(!ownerApp)loadSlots();}),
   const SizedBox(height:18),
   DropdownButtonFormField<String>(isExpanded:true,initialValue:frequency,decoration:const InputDecoration(labelText:'Repeat',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),items:frequencies.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value))).toList(),onChanged:busy?null:(v)=>setState(()=>frequency=v??'once')),
   if(frequency!='once')const SizedBox(height:18),
   if(frequency!='once')DropdownButtonFormField<int>(isExpanded:true,initialValue:count,decoration:const InputDecoration(labelText:'Number of appointments',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),items:[for(var i=2;i<=30;i++)DropdownMenuItem(value:i,child:Text('$i'))],onChanged:busy?null:(v)=>setState(()=>count=v??7)),
   const SizedBox(height:24),
   Text('Schedule',style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700)),
   const SizedBox(height:12),
   if(ownerApp)ListTile(title:Text(selected==null?'Choose start date and time (IST)':stamp(selected!.millisecondsSinceEpoch~/1000)),trailing:const Icon(Icons.calendar_month),onTap:busy?null:pickStart)
   else...[
    const Text('Select an available first appointment'),
    const SizedBox(height:14),
    if(!loading&&free.isEmpty)const EmptyPanel('No available slots for this duration.'),
    if(free.isNotEmpty)DropdownButtonFormField<DateTime>(key:ValueKey(duration),initialValue:selected,isExpanded:true,decoration:const InputDecoration(labelText:'Start time (IST)',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),items:[for(final x in free)DropdownMenuItem(value:DateTime.fromMillisecondsSinceEpoch((x['start'] as num).toInt()*1000,isUtc:true),child:Text(stamp(x['start'])))],onChanged:busy?null:(v)=>setState(()=>selected=v)),
   ],
   const SizedBox(height:24),
   Text('Ceremony location',style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700)),
   const SizedBox(height:16),
   TextField(controller:venue,decoration:const InputDecoration(labelText:'Full ceremony address',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),maxLength:300,maxLines:2),
   const SizedBox(height:10),
   TextField(controller:notes,decoration:const InputDecoration(labelText:'Notes (optional)',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),maxLength:120),
   const SizedBox(height:12),
   Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Booking summary',style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700)),
    const SizedBox(height:8),
    Text((frequency=='once'?1:count).toString()+' appointment(s) · '+money(widget.fees[ceremony])+' per appointment'),
    const SizedBox(height:6),
    const Text('Pay later. All occurrences are reserved together or none are booked.'),
   ]))),
   const SizedBox(height:16),
   FilledButton(onPressed:busy||selected==null?null:submit,child:Text(busy?'Saving…':frequency=='once'?'Confirm appointment':'Confirm appointments')),
  ],
 ])));
}
).firstMatch(tag);
     if(match==null)continue;
     final code=int.tryParse(match.group(1)!)??0;
     final assets=records(release['assets']).where((a)=>a['state']=='uploaded'&&a['size'] is num&&(a['size'] as num)>0).map((a)=>str(a['name'])).toSet();
     if(code<=best||!assets.containsAll(['Vedora-customer-release.apk','Vedora-pandit-release.apk','Vedora-customer-release.apk.sha256','Vedora-pandit-release.apk.sha256']))continue;
     best=code;
     v={'native_version_code':code,'store_url':'https://github.com/AMANMISHRA1511/vendora/releases/download/$tag/Vedora-${ownerApp?'pandit':'customer'}-release.apk'};
    }
   }
   final u=Uri.tryParse(str(v['store_url']));
   final audience=ownerApp?'pandit':'customer';
   final trusted=u!=null&&u.scheme=='https'&&u.userInfo.isEmpty&&(u.host=='uptodown.com'||u.host.endsWith('.uptodown.com')||u.host=='play.google.com'||(u.host=='github.com'&&RegExp(r'^/AMANMISHRA1511/vendora/releases/download/production-[0-9a-f]{12}-v[0-9]+/Vedora-(customer|pandit)-release\.apk$').hasMatch(u.path)&&u.path.endsWith('/Vedora-$audience-release.apk')));
   if(v['native_version_code'] is num&&v['native_version_code']>installedBuild&&trusted){
    if(!mounted)return;
    final accept=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Update available'),content:const Text('A newer verified production APK is available. Download and install it to keep your existing app up to date.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Later')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Update now'))]));
    if(accept==true&&!await launchUrl(u,mode:LaunchMode.externalApplication))notify('Could not open the download.');
   }else{notify('You are up to date.');}
  }catch(e){notify('Could not check for updates.');}
 }

 List<Widget> customerHome(){
  final names=serviceNames();
  return [
   DevotionalHero(admin:false,name:ownerName,action:()=>book()),
   const SizedBox(height:11),
   Row(children:[QuickTile('Book puja',Icons.calendar_today,()=>book()),QuickTile('Puja essentials',Icons.card_giftcard,()=>go(2)),QuickTile('Chat with Pandit',Icons.headset_mic_outlined,()=>go(3)),QuickTile('Call now',Icons.call_outlined,callOwner)]),
   SectionTitle('Puja services',action:'View all',onTap:()=>book()),
   if(loaded&&names.isEmpty)const EmptyPanel('No services have been published yet.'),
   if(names.isNotEmpty)SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[for(final n in names)SizedBox(width:158,child:PhotoCard(name:n,description:'Personal ceremony appointment',price:money(object(providersFor(n).first['service_prices'])[n]??providersFor(n).first['price']),art:serviceArt(n),button:'Book now',action:()=>book(n)))])),
   const SizedBox(height:15),ShopBanner(onTap:()=>go(2)),
   SectionTitle('Puja essentials',action:'View all',onTap:()=>go(2)),
   if(loaded&&products.isEmpty)const EmptyPanel('No products have been published yet.'),
   for(final p in products.take(3))productTile(p),
  ];
 }
 List<Widget> ownerHome(){
  final today=DateTime.now().toUtc().add(const Duration(hours:5,minutes:30)).toIso8601String().substring(0,10);
  final todays=orders.where((o)=>o['kind']=='appointment'&&day(o['start'])==today).toList();
  return [
   DevotionalHero(admin:true,name:signedIn?str(user['name'],'Pandit Ji'):'Pandit Ji',action:addSlot),
   const SizedBox(height:10),
   if(!signedIn)const EmptyPanel('Sign in or create your Pandit account to manage appointments.',icon:Icons.lock_outline),
   Row(children:[MetricCard('Today’s appointments',signedIn?todays.length.toString():'—',Icons.calendar_month,const Color(0xffffecd0)),MetricCard('Verified earnings · all time',signedIn?money(metrics['paid']):'—',Icons.payments_outlined,const Color(0xffffe3b5))]),
   Row(children:[MetricCard('Confirmed bookings',signedIn?str(metrics['bookings'],'0'):'—',Icons.event_available,const Color(0xfff4eefb)),MetricCard('Customers',signedIn?customers.length.toString():'—',Icons.people_outline,const Color(0xffedf7ed))]),
   const SectionTitle('Quick actions'),
   if(signedIn&&!preview)FilledButton.icon(onPressed:()=>scheduleSeries(),icon:const Icon(Icons.event_available),label:const Text('Book customer appointment')),
   Row(children:[QuickTile('Availability',Icons.event_available,addSlot),QuickTile('Products',Icons.inventory_2_outlined,()=>go(2)),QuickTile('Bookings',Icons.calendar_today,()=>go(1)),QuickTile('Settings',Icons.settings_outlined,()=>go(4))]),
   if(signedIn)...[
   SectionTitle('UPI payment reviews',action:'Settings',onTap:paymentSettings),
   if(records(admin['manual_payments']).isEmpty)const EmptyPanel('No submitted UPI payments.'),
   for(final p in records(admin['manual_payments']))Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(str(p['customer'])+' · '+money(p['amount'])),SelectableText('UTR: '+str(p['reference'])),Text('Status: '+str(p['status'])),
    if(['review','expired'].contains(p['status']))Wrap(spacing:8,children:[FilledButton(onPressed:()=>reviewManual(p,true),child:const Text('Verify receipt')),OutlinedButton(onPressed:()=>reviewManual(p,false),child:const Text('Reject'))])
   ]))),
   ],
   const SectionTitle('Appointment calendar'),
   Card(color:Colors.white,child:CalendarDatePicker(initialDate:DateTime.now(),firstDate:DateTime.now().subtract(const Duration(days:365)),lastDate:DateTime.now().add(const Duration(days:365)),onDateChanged:(d){final key=d.toIso8601String().substring(0,10);notify(slots.where((s)=>day(s['start'])==key).length.toString()+' scheduled slots');})),
   SectionTitle('Today’s bookings',action:'View all',onTap:()=>go(1)),
   if(todays.isEmpty)const EmptyPanel('No appointments to display.'),
   for(final o in todays)orderTile(o),
   SectionTitle('Recent customers',action:'View all',onTap:()=>go(3)),
   if(customers.isEmpty)const EmptyPanel('No customer records to display.'),
   for(final u in customers.take(3))ListTile(leading:const CircleAvatar(child:Icon(Icons.person_outline)),title:Text(str(u['name'])),subtitle:Text(str(u['email']))),
  ];
 }
 Widget productTile(Json p)=>Card(color:Colors.white,child:ListTile(leading:ClipRRect(borderRadius:BorderRadius.circular(8),child:p['image']!=null?Image.memory(base64Decode(str(p['image'])),width:62,height:62,fit:BoxFit.cover):Image.asset(photoAsset(p['art']),width:62,height:62,fit:BoxFit.cover)),title:Text(str(p['name'])),subtitle:Text(money(p['price'])+' · '+str(p['stock'])+' in stock'),trailing:TextButton(onPressed:ownerApp?()=>editProduct(p):(p['stock'] is num&&p['stock']>0?()=>buy(p):null),child:Text(ownerApp?'Edit':'Order'))));
 Future<void> scheduleSeries({bool manage=false})async{
  if(!await requireAccount()||!mounted)return;
  if(preview){notify('Live appointments are unavailable in this build.');return;}
  try{
   final fees=ownerApp?object(await api.call('/pandit/prices')):object(pandits.isEmpty?null:pandits.first['service_prices']);
   final names=ownerApp?fees.keys.toList():serviceNames();
   if(!mounted)return;
   if(!manage&&(names.isEmpty||(ownerApp&&customers.isEmpty))){notify('Publish services and link a customer first.');return;}
   final changed=await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>SeriesPage(api:api,customers:customers,names:names,fees:fees,provider:pandits.isEmpty?'':str(pandits.first['id']),manage:manage)));
   if(changed==true&&mounted)await load();
  }catch(e){if(mounted)notify(e.toString());}
 }
 List<Widget> pages(){
  if(tab==0)return ownerApp?ownerHome():customerHome();
  if(tab==1)return [
   SectionTitle(ownerApp?'Bookings & availability':'My bookings'),
   if(ownerApp)...[FilledButton.icon(onPressed:regularAvailability,icon:const Icon(Icons.event_repeat),label:const Text('Regular availability')),OutlinedButton.icon(onPressed:()=>addSlot(),icon:const Icon(Icons.add),label:const Text('Add individual slot'))],
   if(signedIn&&!preview)...[FilledButton.icon(onPressed:()=>scheduleSeries(),icon:const Icon(Icons.event_repeat),label:Text(ownerApp?'Book customer appointment':'Book recurring appointment')),OutlinedButton.icon(onPressed:()=>scheduleSeries(manage:true),icon:const Icon(Icons.calendar_month),label:const Text('Manage booking series'))],
   if(!signedIn)const EmptyPanel('Sign in to view your bookings.'),
   if(signedIn&&orders.isEmpty)const EmptyPanel('No bookings yet.'),
   for(final o in orders)...[orderTile(o,trailing:!ownerApp&&o['balance'] is num&&o['balance']>0&&['confirmed','pending'].contains(o['status'])?TextButton(onPressed:()=>payBalance(o),child:const Text('Pay balance')):null),if(!ownerApp&&o['kind']=='appointment')Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:()=>repeatBooking(o),icon:const Icon(Icons.repeat),label:const Text('Book again')))],
   if(!ownerApp)for(final o in orders.where((item)=>item['can_cancel']==true))TextButton(onPressed:()=>cancelBooking(o),child:Text('Cancel '+stamp(object(o['appointment'])['start'])+' booking')),
   if(ownerApp)...[const SectionTitle('Availability'),if(slots.isEmpty)const EmptyPanel('No appointment slots have been added.'),for(final s in slots)Card(child:ListTile(title:Text(stamp(s['start'])),subtitle:Text(s['reserved_by']==null?'Available':'Reserved'),onTap:s['reserved_by']==null?()=>addSlot(s):null,trailing:s['reserved_by']==null?IconButton(icon:const Icon(Icons.delete_outline),onPressed:()async{if(!allowLive())return;final ok=await run(()async{await api.call(calendarPath+'/slots/'+Uri.encodeComponent(str(s['id'])),method:'DELETE');});if(ok)await load();}):null))]
  ];
  if(tab==2){
   final ps=ownerApp?records(admin['products']):products;
   return [if(ownerApp&&signedIn)...[SectionTitle('Puja services',action:'Edit services',onTap:editProfile),if(str(object(admin['profile'])['specialty']).trim().isEmpty)const EmptyPanel('Add ceremony names and an appointment fee to allow customers to book.'),FilledButton.icon(onPressed:editProfile,icon:const Icon(Icons.edit_outlined),label:const Text('Manage puja services')),OutlinedButton(onPressed:editPrices,child:const Text('Manage puja prices'))],const SectionTitle('Puja essentials'),if(ownerApp&&signedIn)FilledButton.icon(onPressed:()=>editProduct(),icon:const Icon(Icons.add),label:const Text('Add product')),if(ps.isEmpty)const EmptyPanel('No products have been published.'),for(final p in ps)productTile(p)];
  }
  if(tab==3)return [
   if(ownerApp)...[const SectionTitle('Customers'),if(customers.isEmpty)const EmptyPanel('No customers yet.'),for(final u in customers)Card(child:ListTile(title:Text(str(u['name'])),subtitle:Text(str(u['email']))))],
   const SectionTitle('Messages'),if(!ownerApp)FilledButton(onPressed:startChat,child:const Text('Start conversation')),
   if(chats.isEmpty)const EmptyPanel('No conversations yet.'),
   for(final c in chats)Card(child:ListTile(leading:const Icon(Icons.chat_bubble_outline),title:Text(str(c['name'])),subtitle:Text(str(c['latest'],'No messages yet')),onTap:()=>openChat(c))),
  ];
  return [
   SectionTitle(ownerApp?'Account & settings':'My account'),
   if(!signedIn)...[FilledButton(onPressed:()=>auth(false),child:const Text('Sign in')),OutlinedButton(onPressed:()=>auth(true),child:Text('Create account'))]
   else...[Card(child:ListTile(leading:const CircleAvatar(child:Icon(Icons.person_outline)),title:Text(str(user['name'])),subtitle:Text(str(user['email'])))),
    if(!ownerApp&&!preview)ListTile(title:const Text('Edit profile'),onTap:editCustomer),
    if(ownerApp)ListTile(title:const Text('Your Pandit code'),subtitle:SelectableText(str(user['pandit_code'],str(user['id']))),trailing:IconButton(tooltip:'Copy Pandit code',icon:const Icon(Icons.copy),onPressed:()async{await Clipboard.setData(ClipboardData(text:str(user['pandit_code'],str(user['id']))));if(mounted)notify('Pandit code copied');})),
    if(!ownerApp&&object(user['pandit']).isEmpty)OutlinedButton(onPressed:choosePandit,child:const Text('Link your Pandit')),
    if(!ownerApp&&object(user['pandit']).isNotEmpty)ListTile(title:const Text('My Pandit'),subtitle:Text(str(object(user['pandit'])['name']))),
    if(ownerApp)...[
    ListTile(leading:const Icon(Icons.edit_outlined),title:const Text('Business profile'),onTap:editProfile),
    ListTile(leading:const Icon(Icons.currency_rupee),title:const Text('Puja pricing'),onTap:editPrices),
    ListTile(leading:const Icon(Icons.account_balance_wallet_outlined),title:const Text('Payment settings'),onTap:paymentSettings),
   ],OutlinedButton(onPressed:logout,child:const Text('Sign out'))],
   if(signedIn)ListTile(
    leading:const Icon(Icons.notifications_active_outlined),
    title:const Text('Background push notifications'),
    subtitle:Text(!canEnablePush(cfg,str(user['id']),push.initialized)?'Firebase setup pending · live inbox still works':push.enabled?'Enabled on this device':'Enable free booking, payment and chat alerts'),
    trailing:Switch(value:push.enabled,onChanged:busy||!canEnablePush(cfg,str(user['id']),push.initialized)?null:(value)async{
     if(value){final ok=await push.enable(cfg,str(user['id']));if(mounted)notify(ok?'Push notifications enabled':'Push registration or permission unavailable');}
     else{await push.disable();if(mounted)notify('Background push disabled');}
     if(mounted)setState((){});
    }),
   ),
   if(signedIn&&push.enabled)OutlinedButton.icon(onPressed:busy?null:()async{try{await push.test();if(mounted)notify('Test notification queued. Check your phone notification bar.');}catch(e){if(mounted)notify(e.toString().replaceFirst('Exception: ',''));}},icon:const Icon(Icons.notifications_active_outlined),label:const Text('Send test notification')),
   ListTile(leading:const Icon(Icons.lock_outline),title:const Text('App lock'),subtitle:const Text('App PIN, fingerprint, Face ID and auto-lock'),onTap:()async{final lock=AppLock.of(context);await lock.configure(context);}),
   ListTile(leading:const Icon(Icons.privacy_tip_outlined),title:const Text('Privacy policy'),onTap:()async{try{if(!await launchUrl(Uri.parse(origin+'/static/privacy.html')))notify('Could not open privacy policy.');}catch(_){notify('Could not open privacy policy.');}}),
   ListTile(leading:const Icon(Icons.system_update_alt),title:const Text('Check app updates'),onTap:checkUpdate),
   ListTile(leading:const Icon(Icons.info_outline),title:const Text('About Vedora'),onTap:()=>showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('About Vedora'),content:SingleChildScrollView(child:FutureBuilder<String>(future:DefaultAssetBundle.of(ctx).loadString('assets/photos/CREDITS.txt'),builder:(ctx,s)=>SelectableText(s.data??'Loading image licenses…'))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]))),
  ];
 }
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(backgroundColor:ownerApp?brown:ivory,foregroundColor:ownerApp?Colors.white:maroon,leading:IconButton(icon:const Icon(Icons.menu),onPressed:()=>go(4)),title:Row(children:[const Icon(Icons.local_florist,color:Color(0xffdc942c),size:31),const SizedBox(width:8),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('Vedora',style:TextStyle(color:ownerApp?Colors.white:maroon,fontFamily:'serif',fontWeight:FontWeight.bold,fontSize:24)),Text(ownerApp?'Pandit Ji Admin':ownerName,overflow:TextOverflow.ellipsis,style:TextStyle(color:ownerApp?Colors.white70:brown,fontSize:11))]))]),actions:[IconButton(tooltip:'Notifications',onPressed:openNotifications,icon:Badge(isLabelVisible:unread>0,label:Text(unread.toString()),child:const Icon(Icons.notifications_none))),IconButton(tooltip:'Account',icon:const Icon(Icons.person_outline),onPressed:()=>go(4))]),
  body:RefreshIndicator(onRefresh:load,child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(12),children:[
   if(loaded&&preview)Padding(padding:const EdgeInsets.symmetric(vertical:6),child:Text(accountMode?'Account registration open · Bookings pending':'Read-only preview · Production activation pending',style:const TextStyle(fontSize:11,color:maroon))),
   if(loaded&&error.isNotEmpty)EmptyPanel(error,icon:Icons.error_outline),
   ...pages(),
  ])),
  bottomNavigationBar:NavigationBar(backgroundColor:ownerApp?brown:ivory,indicatorColor:const Color(0xffffe1b0),labelTextStyle:WidgetStateProperty.all(TextStyle(fontSize:10,color:ownerApp?Colors.white:maroon)),selectedIndex:tab,onDestinationSelected:go,destinations:[
   NavigationDestination(icon:Icon(Icons.home_outlined,color:ownerApp?Colors.white:maroon),label:ownerApp?'Dashboard':'Home'),
   NavigationDestination(icon:Icon(Icons.calendar_month,color:ownerApp?Colors.white:maroon),label:'Bookings'),
   NavigationDestination(icon:Icon(Icons.inventory_2_outlined,color:ownerApp?Colors.white:maroon),label:ownerApp?'Services':'Products'),
   NavigationDestination(icon:Icon(ownerApp?Icons.people_outline:Icons.chat_bubble_outline,color:ownerApp?Colors.white:maroon),label:ownerApp?'Customers':'Chat'),
   NavigationDestination(icon:Icon(Icons.person_outline,color:ownerApp?Colors.white:maroon),label:ownerApp?'Settings':'Account'),
  ]));
}

class ChatPage extends StatefulWidget{
 final Api api;final Json chat;
 const ChatPage({super.key,required this.api,required this.chat});
 @override State<ChatPage> createState()=>_ChatPageState();
}
class _ChatPageState extends State<ChatPage>{
 final controller=TextEditingController();List<Json> messages=[];String error='';bool sending=false,loading=false,disposed=false;late final LiveFeed feed;
 String get path=>'/chats/'+Uri.encodeComponent(str(widget.chat['id']));
 @override void initState(){super.initState();feed=LiveFeed(widget.api,refresh,(_){ });refresh();feed.start();}
 @override void dispose(){disposed=true;feed.stop();controller.dispose();super.dispose();}
 Future<void> refresh()async{if(loading||disposed)return;loading=true;try{final r=records(await widget.api.call(path));if(mounted)setState(()=>messages=r);}catch(e){if(mounted)setState(()=>error=e.toString());}finally{loading=false;}}
 Future<void> send()async{if(sending||controller.text.trim().isEmpty)return;setState(()=>sending=true);try{await widget.api.call(path,body:{'body':controller.text.trim()});controller.clear();await refresh();}catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>sending=false);}}
 Future<void> edit(Json m)async{final c=TextEditingController(text:str(m['body']));final value=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Edit message'),content:TextField(controller:c,maxLength:2000),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const Text('Save'))]));c.dispose();if(value==null||value.isEmpty||!mounted)return;try{await widget.api.call(path+'/messages/'+Uri.encodeComponent(str(m['id'])),method:'PUT',body:{'body':value});await refresh();}catch(e){if(mounted)setState(()=>error=e.toString());}}
 Future<void> upload(String name,Uint8List bytes)async{
  if(sending||!mounted)return;
  if(bytes.isEmpty||bytes.length>5*1024*1024){setState(()=>error='Choose a file under 5 MB.');return;}
  setState((){sending=true;error='';});
  try{await widget.api.call(path+'/attachments',body:{'filename':name,'content':base64Encode(bytes)});await refresh();}
  catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>sending=false);}
 }
 Future<void> attach()async{
  if(sending)return;
  try{
   final choice=await showModalBottomSheet<String>(context:context,builder:(ctx)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[
    ListTile(leading:const Icon(Icons.photo_library),title:const Text('Gallery'),onTap:()=>Navigator.pop(ctx,'gallery')),
    ListTile(leading:const Icon(Icons.camera_alt),title:const Text('Camera'),onTap:()=>Navigator.pop(ctx,'camera')),
    ListTile(leading:const Icon(Icons.attach_file),title:const Text('Image or PDF file'),onTap:()=>Navigator.pop(ctx,'file')),
   ])));
   if(choice==null||!mounted)return;
   if(choice=='file'){final r=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['pdf','png','jpg','jpeg','m4a'],withData:true);if(r==null)return;final f=r.files.single;if(f.bytes==null)throw StateError('File could not be read.');await upload(f.name,f.bytes!);}
   else{final f=await ImagePicker().pickImage(source:choice=='camera'?ImageSource.camera:ImageSource.gallery,imageQuality:85,maxWidth:1800);if(f!=null)await upload(f.name,await f.readAsBytes());}
  }catch(e){if(mounted)setState(()=>error=e.toString());}
 }
 Future<void> voice()async{
  if(sending)return;
  final bytes=await showDialog<Uint8List>(context:context,builder:(_)=>const VoiceComposer());
  if(bytes!=null&&mounted)await upload('voice-'+DateTime.now().millisecondsSinceEpoch.toString()+'.m4a',bytes);
 }
 Future<void> openAttachment(Json m)async{
  try{final data=object(await widget.api.call(path+'/attachments/'+Uri.encodeComponent(str(m['id']))));final bytes=base64Decode(str(data['content']));if(mounted)await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>AttachmentViewer(bytes:bytes,name:str(data['filename'],'attachment'),mime:str(data['mime']))));}
  catch(e){if(mounted)setState(()=>error=e.toString());}
 }
 Future<void> call(bool video)=>VedoraCall.open(context,api:widget.api,chatId:str(widget.chat['id']),name:str(widget.chat['name'],'Vedora contact'),video:video);
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(str(widget.chat['name'],'Conversation')),actions:[IconButton(tooltip:'Voice call',onPressed:()=>call(false),icon:const Icon(Icons.call)),IconButton(tooltip:'Video call',onPressed:()=>call(true),icon:const Icon(Icons.videocam))]),body:SafeArea(child:Column(children:[if(error.isNotEmpty)Text(error),Expanded(child:ListView(padding:const EdgeInsets.all(12),children:[if(messages.isEmpty)const EmptyPanel('No messages yet.'),for(final m in messages)Align(alignment:m['mine']==true||m['mine']==1?Alignment.centerRight:Alignment.centerLeft,child:Card(color:m['mine']==true||m['mine']==1?const Color(0xffffe4bc):Colors.white,child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(str(m['body'])),if(m['filename']!=null)TextButton.icon(onPressed:()=>openAttachment(m),icon:const Icon(Icons.download),label:Text(m['mime']=='audio/mp4'?'Play voice message':'Preview / save')),if((m['mine']==true||m['mine']==1)&&m['filename']==null)TextButton(onPressed:()=>edit(m),child:const Text('Edit')),Text(stamp(m['created'])+(m['edited_at']!=null?' · Edited':''),style:const TextStyle(fontSize:10))]))))])),Padding(padding:const EdgeInsets.all(10),child:Row(children:[IconButton(tooltip:'Attach file',onPressed:sending?null:attach,icon:const Icon(Icons.attach_file)),Expanded(child:TextField(controller:controller,maxLength:2000,decoration:const InputDecoration(hintText:'Write a message'))),IconButton(tooltip:'Voice message',onPressed:sending?null:voice,icon:const Icon(Icons.mic)),IconButton(onPressed:sending?null:send,icon:const Icon(Icons.send))]))])));
}

class SeriesPage extends StatefulWidget{
 final Api api;final List<Json> customers;final List<String> names;final Json fees;final String provider;final bool manage;
 const SeriesPage({super.key,required this.api,required this.customers,required this.names,required this.fees,required this.provider,required this.manage});
 @override State<SeriesPage> createState()=>_SeriesPageState();
}
class _SeriesPageState extends State<SeriesPage>{
 final venue=TextEditingController(),notes=TextEditingController();
 late String customer,ceremony,frequency;
 int duration=60,count=7;
 DateTime? selected;
 List<Json> free=[],series=[];
 bool busy=false,loading=false,changed=false;
 String error='';
 static const frequencies={'once':'One appointment','daily':'Every day','alternate':'Alternate days','weekly':'Every week','monthly':'Every month'};
 @override void initState(){super.initState();customer=widget.customers.isEmpty?'':str(widget.customers.first['id']);ceremony=widget.names.isEmpty?'':widget.names.first;frequency=ownerApp?'once':'daily';if(widget.manage){loadSeries();}else if(!ownerApp){loadSlots();}}
 @override void dispose(){venue.dispose();notes.dispose();super.dispose();}
 Future<void> loadSeries()async{
  setState(()=>loading=true);
  try{final data=records(await widget.api.call('/appointment-series'));if(mounted)setState(()=>series=data);}catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>loading=false);}
 }
 Future<void> loadSlots()async{
  final d=duration;
  setState((){loading=true;selected=null;free=[];error='';});
  try{final data=records(await widget.api.call('/pandits/'+Uri.encodeComponent(widget.provider)+'/slots?duration=$d'));if(mounted&&d==duration)setState(()=>free=data.where((s)=>s['start'] is num&&s['end'] is num&&((s['end'] as num)-(s['start'] as num))==d*60).toList());}catch(e){if(mounted&&d==duration)setState(()=>error=e.toString());}finally{if(mounted&&d==duration)setState(()=>loading=false);}
 }
 Future<void> pickStart()async{
  final now=DateTime.now().toUtc().add(const Duration(hours:5,minutes:30));
  final today=DateTime(now.year,now.month,now.day);
  final date=await showDatePicker(context:context,initialDate:today,firstDate:today,lastDate:today.add(const Duration(days:365)));
  if(date==null||!mounted)return;
  final tm=await showTimePicker(context:context,initialTime:TimeOfDay(hour:now.hour,minute:now.minute));
  if(tm==null||!mounted)return;
  setState(()=>selected=DateTime.utc(date.year,date.month,date.day,tm.hour,tm.minute).subtract(const Duration(hours:5,minutes:30)));
 }
 Future<void> submit()async{
  if(busy||selected==null||venue.text.trim().length<10||ceremony.isEmpty){setState(()=>error='Choose service, time and complete address.');return;}
  if(!selected!.isAfter(DateTime.now())){setState(()=>error='Choose a future time.');return;}
  final n=frequency=='once'?1:count;
  final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Confirm appointments'),content:Text('$n appointment(s), $ceremony. Fee per appointment: '+money(widget.fees[ceremony])+'. Bookings are unpaid (pay later). All dates must be available.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm'))]));
  if(accepted!=true||!mounted)return;
  setState((){busy=true;error='';});
  try{
   final result=object(await widget.api.call('/appointment-series',body:{'customer_id':customer,'ceremony':ceremony,'start':selected!.toUtc().toIso8601String(),'duration':duration,'frequency':frequency,'count':n,'venue':venue.text.trim(),'notes':notes.text.trim(),'expected_unit_total':widget.fees[ceremony]}));
   if(mounted){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(str(result['count'])+' appointments confirmed; payment due.')));Navigator.pop(context,true);}
  }catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> cancel(Json item)async{
  final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Cancel booking series?'),content:const Text('Only eligible future unpaid appointments are cancelled. Paid bookings and appointments within the notice period are retained.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Keep')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Cancel eligible appointments'))]));
  if(accepted!=true||!mounted)return;
  setState(()=>busy=true);
  try{final result=object(await widget.api.call('/appointment-series/'+Uri.encodeComponent(str(item['id']))+'/cancel',body:{}));if(mounted){changed=true;ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Cancelled: '+str(result['cancelled'])+' · Retained: '+str(result['retained']))));await loadSeries();}}catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.manage?'Booking series':ownerApp?'Book customer':'Recurring appointment'),leading:IconButton(icon:const Icon(Icons.arrow_back),onPressed:()=>Navigator.pop(context,changed))),body:SafeArea(child:ListView(padding:const EdgeInsets.fromLTRB(20,20,20,32),children:[
  if(error.isNotEmpty)Text(error,style:TextStyle(color:Theme.of(context).colorScheme.error)),
  if(loading)const LinearProgressIndicator(),
  if(widget.manage)...[
   if(series.isEmpty&&!loading)const EmptyPanel('No booking series.'),
   for(final item in series)Card(child:ListTile(title:Text(frequencies[item['frequency']]??str(item['frequency'])),subtitle:Text(str(item['customer'])+' · '+str(item['remaining'])+' confirmed'),trailing:TextButton(onPressed:busy||item['remaining']==0?null:()=>cancel(item),child:const Text('Cancel series')))),
   OutlinedButton(onPressed:busy?null:loadSeries,child:const Text('Refresh')),
  ]else...[
   Text('Service details',style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700)),
   if(ownerApp)const SizedBox(height:18),
   if(ownerApp)DropdownButtonFormField<String>(isExpanded:true,initialValue:customer,decoration:const InputDecoration(labelText:'Customer',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),items:widget.customers.map((u)=>DropdownMenuItem(value:str(u['id']),child:Text(str(u['name'])))).toList(),onChanged:busy?null:(v)=>setState(()=>customer=v??customer)),
   const SizedBox(height:18),
   DropdownButtonFormField<String>(isExpanded:true,initialValue:ceremony,decoration:const InputDecoration(labelText:'Puja service',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),items:widget.names.map((n)=>DropdownMenuItem(value:n,child:Text(n))).toList(),onChanged:busy?null:(v)=>setState(()=>ceremony=v??ceremony)),
   const SizedBox(height:18),
   DropdownButtonFormField<int>(isExpanded:true,initialValue:duration,decoration:const InputDecoration(labelText:'Duration',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),items:[for(final d in [15,30,45,60,90,120,180])DropdownMenuItem(value:d,child:Text('$d minutes'))],onChanged:busy?null:(v){setState(()=>duration=v??60);if(!ownerApp)loadSlots();}),
   const SizedBox(height:18),
   DropdownButtonFormField<String>(isExpanded:true,initialValue:frequency,decoration:const InputDecoration(labelText:'Repeat',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),items:frequencies.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value))).toList(),onChanged:busy?null:(v)=>setState(()=>frequency=v??'once')),
   if(frequency!='once')const SizedBox(height:18),
   if(frequency!='once')DropdownButtonFormField<int>(isExpanded:true,initialValue:count,decoration:const InputDecoration(labelText:'Number of appointments',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),items:[for(var i=2;i<=30;i++)DropdownMenuItem(value:i,child:Text('$i'))],onChanged:busy?null:(v)=>setState(()=>count=v??7)),
   const SizedBox(height:24),
   Text('Schedule',style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700)),
   const SizedBox(height:12),
   if(ownerApp)ListTile(title:Text(selected==null?'Choose start date and time (IST)':stamp(selected!.millisecondsSinceEpoch~/1000)),trailing:const Icon(Icons.calendar_month),onTap:busy?null:pickStart)
   else...[
    const Text('Select an available first appointment'),
    const SizedBox(height:14),
    if(!loading&&free.isEmpty)const EmptyPanel('No available slots for this duration.'),
    if(free.isNotEmpty)DropdownButtonFormField<DateTime>(key:ValueKey(duration),initialValue:selected,isExpanded:true,decoration:const InputDecoration(labelText:'Start time (IST)',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),items:[for(final x in free)DropdownMenuItem(value:DateTime.fromMillisecondsSinceEpoch((x['start'] as num).toInt()*1000,isUtc:true),child:Text(stamp(x['start'])))],onChanged:busy?null:(v)=>setState(()=>selected=v)),
   ],
   const SizedBox(height:24),
   Text('Ceremony location',style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700)),
   const SizedBox(height:16),
   TextField(controller:venue,decoration:const InputDecoration(labelText:'Full ceremony address',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),maxLength:300,maxLines:2),
   const SizedBox(height:10),
   TextField(controller:notes,decoration:const InputDecoration(labelText:'Notes (optional)',floatingLabelBehavior:FloatingLabelBehavior.always,contentPadding:EdgeInsets.symmetric(horizontal:16,vertical:18)),maxLength:120),
   const SizedBox(height:12),
   Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Booking summary',style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700)),
    const SizedBox(height:8),
    Text((frequency=='once'?1:count).toString()+' appointment(s) · '+money(widget.fees[ceremony])+' per appointment'),
    const SizedBox(height:6),
    const Text('Pay later. All occurrences are reserved together or none are booked.'),
   ]))),
   const SizedBox(height:16),
   FilledButton(onPressed:busy||selected==null?null:submit,child:Text(busy?'Saving…':frequency=='once'?'Confirm appointment':'Confirm appointments')),
  ],
 ])));
}
