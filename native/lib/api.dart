import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const ownerApp=bool.fromEnvironment('OWNER_APP');
const origin=String.fromEnvironment('API_ORIGIN',defaultValue:'https://vedora-staging.onrender.com');
typedef Json=Map<String,dynamic>;
Json object(dynamic v)=>v is Map?Map<String,dynamic>.from(v):<String,dynamic>{};
List<Json> records(dynamic v)=>v is List?v.whereType<Map>().map((x)=>Map<String,dynamic>.from(x)).toList():[];
String str(dynamic v,[String fallback=''])=>v?.toString()??fallback;
String money(dynamic v)=>'₹'+((v is num?v:0)/100).toStringAsFixed(v is num&&v%100!=0?2:0);
String stamp(dynamic v)=>v is num?DateTime.fromMillisecondsSinceEpoch(v.toInt()*1000,isUtc:true).add(const Duration(hours:5,minutes:30)).toString().substring(0,16)+' IST':'';
String day(dynamic v)=>stamp(v).length>=10?stamp(v).substring(0,10):'';
bool previewConfig(Json cfg)=>cfg['staging']==true||cfg['demo']==true;
List<String> paymentModes(Json cfg)=>[
 if(!previewConfig(cfg)&&cfg['online']==true&&cfg['gateway_test']!=true)'online',
 if(!previewConfig(cfg)&&cfg['manual']==true)'manual',
 if(!previewConfig(cfg)&&cfg['offline']==true)'offline',
];
Uri? verifierUri(Json setup){
 final u=Uri.tryParse(str(setup['verification_url']));
 return setup['available']==true&&setup['kyc_ready']==true&&u!=null&&u.scheme=='https'&&u.host.isNotEmpty&&u.userInfo.isEmpty&&!u.hasFragment?u:null;
}
class Api {
 final storage=const FlutterSecureStorage();
 Uri uri(String path){final u=Uri.parse(origin+'/api'+path);if((u.scheme!='https'&&!(kDebugMode&&origin=='http://127.0.0.1:8765'))||u.userInfo.isNotEmpty)throw StateError('A secure API origin is required.');return u;}
 Future<Map<String,String>> headers()async{final cookie=await storage.read(key:'session');return {'Accept':'application/json','Content-Type':'application/json',if(cookie!=null)'Cookie':cookie};}
 Future<dynamic> call(String path,{Json? body,String? method})async{
  final verb=(method??(body==null?'GET':'POST')).toUpperCase();
  final readOnly=verb=='GET'&&body==null;
  final h=await headers();
  for(var attempt=0;;attempt++){
   final req=http.Request(verb,uri(path))..followRedirects=false;
   req.headers.addAll(h);
   if(body!=null)req.body=jsonEncode(body);
   final c=http.Client();
   try{
    final r=await c.send(req).then(http.Response.fromStream).timeout(Duration(seconds:readOnly?45:30));
    if([502,503,504].contains(r.statusCode)){
     if(readOnly&&attempt<1){}else{throw Exception(readOnly?'Server temporarily unavailable. Please refresh.':'Server response unavailable. Check your account or order history before retrying.');}
    }else{
     if(r.statusCode>=300){
      dynamic detail;try{detail=jsonDecode(r.body)['detail'];}catch(_){}
      throw Exception(detail is String?detail:'Request failed ('+r.statusCode.toString()+')');
     }
     final cookie=r.headers['set-cookie'];
     if(cookie!=null&&cookie.startsWith('vedora_session='))await storage.write(key:'session',value:cookie.split(';').first);
     return jsonDecode(r.body);
    }
   }on TimeoutException{
    if(!readOnly||attempt>=1)throw Exception(readOnly?'The server took too long. Pull down to retry.':'The response timed out. Check your account or order history before retrying.');
   }on http.ClientException{
    if(!readOnly||attempt>=1)throw Exception(readOnly?'Connection interrupted. Check your internet connection and refresh.':'Connection interrupted. Check your account or order history before retrying.');
   }finally{c.close();}
   await Future<void>.delayed(const Duration(seconds:2));
  }
 }
 Future<void> logout()async{try{await call('/logout',body:{});}finally{await storage.delete(key:'session');}}
}
class LiveFeed{
 final Api api;
 final void Function() changed;
 final void Function(bool) status;
 http.Client? client;
 StreamSubscription<String>? subscription;
 Timer? retry;
 bool stopped=true;
 int generation=0;
 LiveFeed(this.api,this.changed,this.status);
 void start(){stop();stopped=false;connect(++generation);}
 Future<void> connect(int n)async{
  if(stopped||n!=generation)return;
  final c=http.Client();client=c;
  try{
   final request=http.Request('GET',api.uri('/live'))..followRedirects=false;
   request.headers.addAll(await api.headers());request.headers['Accept']='text/event-stream';
   if(stopped||n!=generation){c.close();return;}
   final r=await c.send(request).timeout(const Duration(seconds:20));
   if(stopped||n!=generation){c.close();return;}
   if(r.statusCode!=200)throw Exception('Live connection unavailable');
   status(true);changed();
   subscription=r.stream.transform(utf8.decoder).transform(const LineSplitter()).listen((line){if(line=='event: change')changed();},onDone:()=>reconnect(n),onError:(Object e)=>reconnect(n),cancelOnError:true);
  }catch(_){reconnect(n);}
 }
 void reconnect(int n){if(stopped||n!=generation)return;client?.close();status(false);retry?.cancel();retry=Timer(const Duration(seconds:5),()=>connect(n));}
 void stop(){stopped=true;generation++;retry?.cancel();subscription?.cancel();client?.close();status(false);}
}
