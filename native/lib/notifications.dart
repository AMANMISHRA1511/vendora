import 'dart:async';
import 'package:flutter/material.dart';
import 'api.dart';
import 'design.dart';
class NotificationsPage extends StatefulWidget{
 final Api api;
 const NotificationsPage({super.key,required this.api});
 @override State<NotificationsPage> createState()=>_NotificationsPageState();
}
class _NotificationsPageState extends State<NotificationsPage>{
 List<Json> items=[];bool busy=false;String error='';late final LiveFeed feed;Timer? timer;
 @override void initState(){super.initState();feed=LiveFeed(widget.api,refresh,(_){});refresh();feed.start();timer=Timer.periodic(const Duration(seconds:15),(_)=>refresh());}
 @override void dispose(){timer?.cancel();feed.stop();super.dispose();}
 Future<void> refresh()async{if(busy||!mounted)return;busy=true;try{final r=object(await widget.api.call('/notifications'));if(mounted)setState((){items=records(r['items']);error='';});}catch(e){if(mounted)setState(()=>error=e.toString());}finally{busy=false;}}
 Future<void> mark(Json? item)async{try{await widget.api.call('/notifications/read',body:item==null?{'all':true}:{'id':item['id']});await refresh();}catch(e){if(mounted)setState(()=>error=e.toString());}}
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Notifications'),actions:[TextButton(onPressed:()=>mark(null),child:const Text('Read all'))]),body:RefreshIndicator(onRefresh:refresh,child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(12),children:[if(error.isNotEmpty)Text(error),if(items.isEmpty)const EmptyPanel('No notifications yet.'),for(final n in items)Card(child:ListTile(leading:Icon(n['kind']=='chat'?Icons.chat_bubble_outline:Icons.notifications_outlined,color:maroon),title:Text(str(n['title']),style:TextStyle(fontWeight:n['read_at']==null?FontWeight.bold:FontWeight.normal)),subtitle:Text(str(n['body'])+'\n'+stamp(n['created'])),trailing:n['read_at']==null?const Icon(Icons.circle,size:9,color:maroon):null,onTap:()=>mark(n)))])));
}
