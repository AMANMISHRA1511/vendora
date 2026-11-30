import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
const owner = bool.fromEnvironment('OWNER_APP');
const origin = String.fromEnvironment('API_ORIGIN',defaultValue:'https://vedora-staging.onrender.com');
const maroon=Color(0xff800f20);
const gold=Color(0xffffb82e);
final api=Api();
class Api {
 final storage=const FlutterSecureStorage();
 Future<dynamic> call(String path,{Map<String,dynamic>? body,String? method}) async {
 final uri=Uri.parse(origin+'/api'+path);
 if(uri.scheme!='https') throw Exception('HTTPS required');
 final token=await storage.read(key:'session');
 final req=http.Request(method??(body==null?'GET':'POST'),uri);
 req.followRedirects=false;
 req.headers.addAll({'Accept':'application/json','Content-Type':'application/json',if(token!=null)'Cookie':token});
 if(body!=null)req.body=jsonEncode(body);
 final res=await http.Response.fromStream(await req.send().timeout(const Duration(seconds:25)));
 if(res.statusCode>=300)throw Exception('Request failed (${res.statusCode}): ${res.body}');
 final cookie=res.headers['set-cookie'];
 if(cookie!=null&&cookie.startsWith('vedora_session='))await storage.write(key:'session',value:cookie.split(';').first);
 return jsonDecode(res.body);
 }
}
void main()=>runApp(MaterialApp(debugShowCheckedModeBanner:false,title:owner?'Vedora Pandit':'Vedora Customer',theme:ThemeData(useMaterial3:true,colorScheme:ColorScheme.fromSeed(seedColor:maroon),scaffoldBackgroundColor:const Color(0xfffffaf3),filledButtonTheme:FilledButtonThemeData(style:FilledButton.styleFrom(backgroundColor:maroon,minimumSize:const Size(0,48)))),home:const Home()));
class Home extends StatefulWidget{const Home({super.key});@override State<Home> createState()=>_Home();}
class _Home extends State<Home>{
 int tab=0; Map site={}; List items=[]; String error=''; bool busy=false;
 @override void initState(){super.initState();load();}
 Future<void> run(Future<void> Function() f)async{if(busy)return;setState(()=>{busy=true,error=''});try{await f();}catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>busy=false);}}
 Future<void> load()=>run(()async{final s=await api.call('/site');final dynamic d=await api.call(owner?'/owner/calendar':tab==1?'/orders':tab==2?'/products':'/pandits');if(mounted)setState(()=>{site=s as Map,items=d is List?d:[]});});
 Future<Map<String,dynamic>?> form(String title,List<String> fields)async{final c={for(final f in fields)f:TextEditingController()};final result=await showDialog<Map<String,dynamic>>(context:context,builder:(ctx)=>AlertDialog(title:Text(title),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[for(final f in fields)TextField(controller:c[f],obscureText:f=='password'||f=='setup_token',decoration:InputDecoration(labelText:f.replaceAll('_',' ')))])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,{for(final f in fields)f:c[f]!.text}),child:const Text('Continue'))]));for(final v in c.values){v.dispose();}return result;}
 Future<void> auth(bool register)async{final d=await form(register?'Register':'Sign in',register?(owner?['name','email','phone','password','city','specialty','price','setup_token']:['name','email','phone','password']):['email','password']);if(d==null)return;await run(()async{await api.call(register?(owner?'/owner/register':'/register'):(owner?'/owner/login':'/customer/login'),body:d);});await load();}
 Future<void> book(Map p)async{await run(()async{final slots=await api.call('/pandits/${p['id']}/slots') as List;if(!mounted)return;final slot=await showDialog<Map>(context:context,builder:(ctx)=>SimpleDialog(title:const Text('Choose available date & time'),children:[for(final s in slots)SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,s),child:Text(DateTime.fromMillisecondsSinceEpoch((s['start'] as num).toInt()*1000,isUtc:true).add(const Duration(hours:5,minutes:30)).toString().substring(0,16)+' IST')),if(slots.isEmpty)const Padding(padding:EdgeInsets.all(16),child:Text('No free slots'))]));if(slot==null||!mounted)return;final d=await form('Ceremony details',['ceremony','venue','notes']);if(d==null||!mounted)return;final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Confirm appointment'),content:Text('Fee: ₹${(p['price'] as num)/100}. Pay later if enabled by the owner.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm'))]));if(ok!=true)return;await api.call('/orders',body:{...d,'kind':'appointment','slot_id':slot['id'],'mode':'offline'});if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Appointment request saved')));});await load();}
 Future<void> addSlot()async{final d=await form('Add availability',['start','duration']);if(d==null)return;await run(()async{await api.call('/owner/slots',body:d);});await load();}
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(site['name']?.toString()??'Vedora'),actions:[IconButton(onPressed:load,icon:const Icon(Icons.refresh)),IconButton(onPressed:()=>auth(false),icon:const Icon(Icons.person_outline))]),body:RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(16),children:[if(busy)const LinearProgressIndicator(),if(error.isNotEmpty)Text(error,style:const TextStyle(color:maroon)),Container(padding:const EdgeInsets.all(24),decoration:BoxDecoration(color:maroon,borderRadius:BorderRadius.circular(20)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('ॐ',style:TextStyle(color:gold,fontSize:42)),Text(owner?'Namaste, Pandit Ji':'Book authentic puja & rituals',style:const TextStyle(color:Colors.white,fontSize:28,fontWeight:FontWeight.bold)),const SizedBox(height:12),FilledButton(style:FilledButton.styleFrom(backgroundColor:gold,foregroundColor:Colors.black),onPressed:owner?addSlot:()=>auth(false),child:Text(owner?'Add availability':'Sign in to book'))])),const SizedBox(height:16),OutlinedButton(onPressed:()=>auth(true),child:const Text('Create account')),Text(owner?'Appointment calendar':tab==2?'Puja essentials':tab==1?'My bookings':'Puja services',style:Theme.of(context).textTheme.headlineSmall),for(final x in items)Card(child:ListTile(title:Text((x['name']??x['kind']??x['customer']??'Available slot').toString()),subtitle:Text((x['description']??x['status']??x['start']??'').toString()),trailing:!owner&&tab==0?FilledButton(onPressed:()=>book(x),child:const Text('Book')):null))])),bottomNavigationBar:NavigationBar(selectedIndex:tab,onDestinationSelected:(i){setState(()=>tab=i);load();},destinations:const [NavigationDestination(icon:Icon(Icons.home_outlined),label:'Home'),NavigationDestination(icon:Icon(Icons.calendar_month),label:'Bookings'),NavigationDestination(icon:Icon(Icons.shopping_bag_outlined),label:'Products')]));
}
