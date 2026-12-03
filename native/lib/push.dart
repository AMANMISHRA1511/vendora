import 'dart:async';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'api.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

const firebaseConfigured=bool.fromEnvironment('FIREBASE_CONFIGURED');
bool canEnablePush(Json cfg,String account,bool initialized)=>initialized&&account.isNotEmpty&&cfg['push_ready']==true&&!previewConfig(cfg);

@pragma('vm:entry-point')
Future<void> vedoraBackgroundMessage(RemoteMessage message) async {
 if(firebaseConfigured&&Firebase.apps.isEmpty){await Firebase.initializeApp();}
 // Android call pushes are data-only to prevent duplicate system alerts.
 if(defaultTargetPlatform==TargetPlatform.android&&message.data['kind']=='incoming_call'){
  final expires=int.tryParse(message.data['expires_at']??'')??0;
  if(DateTime.now().millisecondsSinceEpoch~/1000>=expires)return;
  final plugin=FlutterLocalNotificationsPlugin();
  await plugin.initialize(const InitializationSettings(android:AndroidInitializationSettings('vedora_icon')));
  await showIncomingCallAlert(plugin,message);
 }
}

Future<void> showIncomingCallAlert(FlutterLocalNotificationsPlugin plugin,RemoteMessage message)async{
 final id=message.data['alert_id']??message.messageId??'call';
 final expires=int.tryParse(message.data['expires_at']??'')??0;
 final remaining=expires-DateTime.now().millisecondsSinceEpoch~/1000;
 if(remaining<=0)return;
 await plugin.show(id.hashCode&0x7fffffff,message.data['title']??'Incoming Vedora call',message.data['body']??'Tap to answer',NotificationDetails(android:AndroidNotificationDetails('vedora_calls_v2','Vedora incoming calls',channelDescription:'Incoming voice and video calls',importance:Importance.max,priority:Priority.max,category:AndroidNotificationCategory.call,visibility:NotificationVisibility.private,playSound:true,enableVibration:true,sound:const RawResourceAndroidNotificationSound('vedora_ring'),audioAttributesUsage:AudioAttributesUsage.notificationRingtone,fullScreenIntent:true,timeoutAfter:remaining*1000,actions:const [AndroidNotificationAction('open_call','Answer',showsUserInterface:true,cancelNotification:true)])),payload:'incoming_call');
}

class PushController {
 final Api api;
 final void Function() refresh;
 final void Function() opened;
 final void Function(String) report;
 final local=FlutterLocalNotificationsPlugin();
 bool initialized=false,enabled=false,disposed=false,working=false,initializing=false,localReady=false;
 String account='',registeredToken='';
 StreamSubscription<RemoteMessage>? foreground,openedSubscription;
 StreamSubscription<String>? tokenSubscription;
 Future<String?> deviceToken(FirebaseMessaging f)async{
  if(defaultTargetPlatform==TargetPlatform.iOS){
   for(var i=0;i<8;i++){
    if(await f.getAPNSToken()!=null)return f.getToken();
    await Future<void>.delayed(const Duration(seconds:1));
   }
   return null;
  }
  return f.getToken();
 }
 final preferenceKey='push_enabled_account';
 PushController(this.api,{required this.refresh,required this.opened,required this.report});
 Future<void> initialize()async{
  if(!firebaseConfigured||disposed||initialized||initializing)return;
  initializing=true;
  try{
   if(Firebase.apps.isEmpty){await Firebase.initializeApp();}
   if(disposed)return;
   FirebaseMessaging.onBackgroundMessage(vedoraBackgroundMessage);
   try{
   await local.initialize(const InitializationSettings(android: AndroidInitializationSettings('vedora_icon'),iOS: DarwinInitializationSettings(requestAlertPermission:false,requestBadgePermission:false,requestSoundPermission:false)),onDidReceiveNotificationResponse:(_){if(!disposed&&enabled){refresh();opened();}});
   await local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(const AndroidNotificationChannel('vedora_alerts_v3','Vedora alerts',description:'Booking, payment and message alerts',importance:Importance.high,playSound:true,sound:RawResourceAndroidNotificationSound('vedora_message'),enableVibration:true));
   await local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(const AndroidNotificationChannel('vedora_calls_v2','Vedora incoming calls',description:'Incoming voice and video calls',importance:Importance.max,playSound:true,sound:RawResourceAndroidNotificationSound('vedora_ring'),audioAttributesUsage:AudioAttributesUsage.notificationRingtone,enableVibration:true));
   localReady=true;
   }catch(_){localReady=false;}
   if(defaultTargetPlatform==TargetPlatform.iOS){await FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(alert:false,badge:false,sound:false);}
   initialized=true;
   foreground=FirebaseMessaging.onMessage.listen((message) async {if(disposed||!enabled)return;refresh();if(!localReady)return;if(defaultTargetPlatform==TargetPlatform.android&&message.data['kind']=='incoming_call'){try{await showIncomingCallAlert(local,message);}catch(_){report('Incoming call alert could not be displayed.');}return;}final title=message.notification?.title??'Vedora';final isCall=title.startsWith('Incoming voice call from ')||title.startsWith('Incoming video call from ');try{await local.show((message.data['alert_id']??message.messageId??DateTime.now().millisecondsSinceEpoch.toString()).hashCode & 0x7fffffff,message.notification?.title??'Vedora',message.notification?.body??'You have a new update. Open the app to view it.',NotificationDetails(android:AndroidNotificationDetails(isCall?'vedora_calls_v2':'vedora_alerts_v3',isCall?'Vedora incoming calls':'Vedora alerts',channelDescription:isCall?'Incoming voice and video calls':'Booking, payment and message alerts',importance:isCall?Importance.max:Importance.high,priority:isCall?Priority.max:Priority.high,category:isCall?AndroidNotificationCategory.call:null,visibility:NotificationVisibility.private,playSound:true,sound:RawResourceAndroidNotificationSound(isCall?'vedora_ring':'vedora_message'),audioAttributesUsage:isCall?AudioAttributesUsage.notificationRingtone:AudioAttributesUsage.notification,enableVibration:true,timeoutAfter:isCall?60000:null),iOS:const DarwinNotificationDetails(presentAlert:true,presentSound:true,presentBadge:true)));}catch(_){if(!disposed)report('Phone notification could not be displayed.');}});
   openedSubscription=FirebaseMessaging.onMessageOpenedApp.listen((_) {if(!disposed){refresh();opened();}});
   tokenSubscription=FirebaseMessaging.instance.onTokenRefresh.listen((token) async {
    if(!disposed&&enabled&&account.isNotEmpty){try{await register(token,account);}catch(_){if(!disposed)report('Push registration needs attention.');}}
   });
   final launch=localReady?await local.getNotificationAppLaunchDetails():null;
   if((await FirebaseMessaging.instance.getInitialMessage()!=null||launch?.didNotificationLaunchApp==true)&&!disposed){refresh();opened();}
  }catch(_){initialized=false;await foreground?.cancel();await openedSubscription?.cancel();await tokenSubscription?.cancel();}
  finally{initializing=false;}
 }
 Future<void> register(String token,String expectedAccount)async{
  if(disposed||!enabled||account!=expectedAccount||expectedAccount.isEmpty||token.isEmpty)return;
  if(registeredToken==token)return;
  await api.call('/push/register',body:{'token':token,'account_id':expectedAccount,'native_calls':defaultTargetPlatform==TargetPlatform.android&&localReady});
  if(!disposed&&enabled&&account==expectedAccount)registeredToken=token;
 }
 Future<void> restore(Json cfg,String nextAccount)async{
  if(disposed||working)return;
  if(account!=nextAccount){account=nextAccount;registeredToken='';enabled=false;}
  if(!initialized&&cfg['push_ready']==true&&!previewConfig(cfg)){await initialize();}
  if(!canEnablePush(cfg,account,initialized))return;
  
  working=true;
  try{
   final target=account;
   final preference=await api.storage.read(key:preferenceKey);
   if(preference=='disabled:$target'||target.isEmpty||disposed||account!=target)return;
   final f=FirebaseMessaging.instance;
   var permission=await f.getNotificationSettings();
   if(permission.authorizationStatus==AuthorizationStatus.notDetermined&&preference!=target){
    await api.storage.write(key:preferenceKey,value:target);
    permission=await f.requestPermission(alert:true,badge:true,sound:true);
   }
   if(permission.authorizationStatus!=AuthorizationStatus.authorized&&permission.authorizationStatus!=AuthorizationStatus.provisional){enabled=false;registeredToken='';return;}
   if(enabled&&registeredToken.isNotEmpty)return;
   enabled=true;
   await f.setAutoInitEnabled(true);
   final token=await deviceToken(f);
   if(token!=null&&token.isNotEmpty){await register(token,target);if(account==target&&registeredToken==token)await api.storage.write(key:preferenceKey,value:target);else enabled=false;}else enabled=false;
  }catch(_){enabled=false;registeredToken='';if(!disposed)report('Push registration unavailable. Live inbox remains available.');}
  finally{working=false;}
 }
 Future<bool> enable(Json cfg,String nextAccount)async{
  if(working||disposed||!canEnablePush(cfg,nextAccount,initialized))return false;
  working=true;
  try{
   account=nextAccount;
   final f=FirebaseMessaging.instance;
   final permission=await f.requestPermission(alert:true,badge:true,sound:true);
   if(permission.authorizationStatus!=AuthorizationStatus.authorized&&permission.authorizationStatus!=AuthorizationStatus.provisional)return false;
   if(disposed||account!=nextAccount)return false;
   await api.storage.write(key:preferenceKey,value:nextAccount);
   enabled=true;
   await f.setAutoInitEnabled(true);
   final token=await deviceToken(f);
   if(token==null||token.isEmpty)throw StateError('No device token');
   await register(token,nextAccount);
   if(disposed||registeredToken!=token)throw StateError('Device registration incomplete');
   await api.storage.write(key:preferenceKey,value:nextAccount);
   return true;
  }catch(_){enabled=false;registeredToken='';return false;}
  finally{working=false;}
 }
 Future<void> test()async{
  if(!enabled||registeredToken.isEmpty)throw StateError('Enable phone notifications first.');
  await api.call('/push/test',body:{});
 }
 Future<void> disable({bool remember=true})async{
  enabled=false;registeredToken='';
  try{await local.cancelAll();}catch(_){}
  try{if(remember&&account.isNotEmpty){await api.storage.write(key:preferenceKey,value:'disabled:$account');}else{await api.storage.delete(key:preferenceKey);}}catch(_){}
  if(!initialized)return;
  try{await api.call('/push/unregister',body:{});}catch(_){}
  try{await FirebaseMessaging.instance.setAutoInitEnabled(false);}catch(_){}
  try{await FirebaseMessaging.instance.deleteToken();}catch(_){}
 }
 Future<void> logout()async{await disable(remember:false);account='';}
 void dispose(){disposed=true;foreground?.cancel();openedSubscription?.cancel();tokenSubscription?.cancel();}
}
