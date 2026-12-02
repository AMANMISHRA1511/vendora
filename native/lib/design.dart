import 'package:flutter/material.dart';
import 'api.dart';

const maroon=Color(0xff781427);
const gold=Color(0xffffbe3e);
const ivory=Color(0xfffffaf2);
const brown=Color(0xff391b15);
const border=Color(0xffeaded0);

String photoAsset(dynamic art){
 final key=['ganesh','griha','havan','satya','puja'].contains(art)?art:'puja';
 return 'assets/photos/$key.jpg';
}
ThemeData vedoraTheme()=>ThemeData(
 useMaterial3:true,colorScheme:ColorScheme.fromSeed(seedColor:maroon,surface:ivory),
 scaffoldBackgroundColor:ivory,
 appBarTheme:const AppBarTheme(backgroundColor:ivory,foregroundColor:maroon,surfaceTintColor:Colors.transparent),
 filledButtonTheme:FilledButtonThemeData(style:FilledButton.styleFrom(backgroundColor:maroon,foregroundColor:Colors.white,minimumSize:const Size(0,46),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(11)))),
 inputDecorationTheme:InputDecorationTheme(filled:true,fillColor:Colors.white,border:OutlineInputBorder(borderRadius:BorderRadius.circular(11))),
);
class DevotionalHero extends StatelessWidget{
 final bool admin;final String name;final VoidCallback action;
 const DevotionalHero({super.key,required this.admin,required this.name,required this.action});
 @override Widget build(BuildContext context)=>ClipRRect(borderRadius:BorderRadius.circular(20),child:Container(
 constraints:const BoxConstraints(minHeight:225),
 decoration:BoxDecoration(color:brown,image:DecorationImage(image:AssetImage(photoAsset(admin?'puja':'ganesh')),fit:BoxFit.cover,alignment:Alignment.centerRight)),
 child:Container(padding:const EdgeInsets.all(20),decoration:const BoxDecoration(gradient:LinearGradient(colors:[Color(0xff3c170c),Color(0xdc3c170c),Color(0x223c170c)],stops:[0,.48,1])),
 child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
 const Text('ॐ  •  VEDIC PUJA',style:TextStyle(color:gold,fontSize:11,letterSpacing:1.7,fontWeight:FontWeight.bold)),
 const SizedBox(height:11),
 Text(admin?'Namaste,':'Book authentic',style:const TextStyle(fontSize:23,color:Colors.white,fontWeight:FontWeight.w700)),
 Text(admin?name:'Puja & Rituals',style:const TextStyle(fontFamily:'serif',fontSize:32,fontWeight:FontWeight.bold,color:gold,height:1.12)),
 if(!admin)Text('with $name',style:const TextStyle(color:Colors.white,fontSize:15)),
 const SizedBox(height:12),
 Text(admin?'Your personal service workspace':'Personal appointments and sacred occasions',style:const TextStyle(fontSize:12,color:Colors.white)),
 const SizedBox(height:14),
 FilledButton.icon(style:FilledButton.styleFrom(backgroundColor:gold,foregroundColor:brown),onPressed:action,icon:Icon(admin?Icons.event_available:Icons.calendar_month),label:Text(admin?'Manage availability':'Book appointment')),
 ]))));
}
class SectionTitle extends StatelessWidget{
 final String title;final String? action;final VoidCallback? onTap;
 const SectionTitle(this.title,{super.key,this.action,this.onTap});
 @override Widget build(BuildContext context)=>Padding(padding:const EdgeInsets.only(top:17,bottom:8),child:Row(children:[Expanded(child:Text(title,style:const TextStyle(fontFamily:'serif',fontSize:22,fontWeight:FontWeight.bold,color:brown))),if(action!=null)TextButton(onPressed:onTap,child:Text(action!))]));
}
class EmptyPanel extends StatelessWidget{
 final String text;final IconData icon;
 const EmptyPanel(this.text,{super.key,this.icon=Icons.inbox_outlined});
 @override Widget build(BuildContext context)=>Card(color:Colors.white,elevation:0,shape:RoundedRectangleBorder(side:const BorderSide(color:border),borderRadius:BorderRadius.circular(14)),child:Padding(padding:const EdgeInsets.all(20),child:Row(children:[Icon(icon,color:maroon),const SizedBox(width:12),Expanded(child:Text(text,style:const TextStyle(color:Color(0xff716254),fontSize:13)))])));
}
class QuickTile extends StatelessWidget{
 final String label;final IconData icon;final VoidCallback onTap;
 const QuickTile(this.label,this.icon,this.onTap,{super.key});
 @override Widget build(BuildContext context)=>Expanded(child:Padding(padding:const EdgeInsets.all(3),child:Material(color:const Color(0xffffefd9),borderRadius:BorderRadius.circular(15),child:InkWell(onTap:onTap,borderRadius:BorderRadius.circular(15),child:Padding(padding:const EdgeInsets.symmetric(horizontal:3,vertical:13),child:Column(children:[Icon(icon,size:27,color:maroon),const SizedBox(height:7),Text(label,textAlign:TextAlign.center,style:const TextStyle(fontSize:11,fontWeight:FontWeight.w600))]))))));
}
class MetricCard extends StatelessWidget{
 final String label,value;final IconData icon;final Color color;
 const MetricCard(this.label,this.value,this.icon,this.color,{super.key});
 @override Widget build(BuildContext context)=>Expanded(child:Card(color:color,elevation:0,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:Padding(padding:const EdgeInsets.all(13),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(icon,color:maroon,size:25),const SizedBox(height:7),Text(label,style:const TextStyle(fontSize:11)),const SizedBox(height:4),Text(value,style:const TextStyle(fontSize:23,fontWeight:FontWeight.bold,color:brown),maxLines:2,overflow:TextOverflow.ellipsis)]))));
}
class PhotoCard extends StatelessWidget{
 final String name,description,price,art,button;final VoidCallback? action;
 const PhotoCard({super.key,required this.name,required this.description,required this.price,required this.art,required this.button,this.action});
 @override Widget build(BuildContext context)=>Card(color:Colors.white,clipBehavior:Clip.antiAlias,elevation:0,shape:RoundedRectangleBorder(side:const BorderSide(color:border),borderRadius:BorderRadius.circular(15)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
 Image.asset(photoAsset(art),height:106,width:double.infinity,fit:BoxFit.cover),
 Padding(padding:const EdgeInsets.all(10),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(name,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w700,fontSize:14,color:brown)),const SizedBox(height:4),Text(description,style:const TextStyle(fontSize:11),maxLines:2,overflow:TextOverflow.ellipsis),const SizedBox(height:7),Text(price,style:const TextStyle(color:maroon,fontWeight:FontWeight.bold,fontSize:14)),const SizedBox(height:6),SizedBox(width:double.infinity,child:FilledButton(onPressed:action,child:Text(button,style:const TextStyle(fontSize:11))))])),
 ]));
}
class ShopBanner extends StatelessWidget{
 final VoidCallback onTap;const ShopBanner({super.key,required this.onTap});
 @override Widget build(BuildContext context)=>ClipRRect(borderRadius:BorderRadius.circular(16),child:Container(decoration:BoxDecoration(color:brown,image:DecorationImage(image:AssetImage(photoAsset('puja')),fit:BoxFit.cover)),child:Container(padding:const EdgeInsets.all(17),decoration:const BoxDecoration(gradient:LinearGradient(colors:[Color(0xff62300c),Color(0x4462300c)])),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Puja Essentials',style:TextStyle(fontFamily:'serif',fontSize:26,color:Colors.white,fontWeight:FontWeight.bold)),const Text('Puja boxes & traditional samagri',style:TextStyle(color:Colors.white,fontSize:12)),const SizedBox(height:10),FilledButton(style:FilledButton.styleFrom(backgroundColor:gold,foregroundColor:brown),onPressed:onTap,child:const Text('Explore shop →'))]))));
}
Widget orderTile(Json row,{VoidCallback? onTap,Widget? trailing}){
 final appointment=object(row['appointment']);
 return Card(color:Colors.white,elevation:0,child:ListTile(leading:const CircleAvatar(backgroundColor:Color(0xffffecd3),foregroundColor:maroon,child:Icon(Icons.event_note_outlined)),title:Text(str(row['customer'],str(row['kind'],'Booking')),style:const TextStyle(fontWeight:FontWeight.w600)),subtitle:Text(stamp(row['start']??appointment['start']??row['created'])+'\n'+money(row['total'])+' · '+str(row['status'])+(row['payment_status']==null?'':' · '+str(row['payment_status']).replaceAll('_',' '))),trailing:trailing,onTap:onTap));
}
