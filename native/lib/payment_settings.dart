import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'api.dart';

class PaymentSettingsPage extends StatefulWidget {
 final Json initial;
 const PaymentSettingsPage({super.key,required this.initial});
 @override State<PaymentSettingsPage> createState()=>_PaymentSettingsPageState();
}
class _PaymentSettingsPageState extends State<PaymentSettingsPage>{
 late final upi=TextEditingController(text:str(widget.initial['upi_id']));
 late final name=TextEditingController(text:str(widget.initial['merchant_name']));
 late final advance=TextEditingController(text:str(widget.initial['advance_percent']));
 late String qr=str(widget.initial['qr']);
 late bool enabled=upi.text.isNotEmpty||qr.isNotEmpty;
 late bool payLater=widget.initial['allow_offline']==1||widget.initial['allow_offline']==true;
 bool picking=false;
 String error='';
 @override void dispose(){upi.dispose();name.dispose();advance.dispose();super.dispose();}
 Future<void> pick()async{
  setState(()=>picking=true);
  try{
   final f=await ImagePicker().pickImage(source:ImageSource.gallery,maxWidth:1024,maxHeight:1024,imageQuality:95);
   if(f==null)return;
   if(await f.length()>2000000)throw Exception('Choose an image under 2 MB.');
   final bytes=await f.readAsBytes();
   if(mounted)setState((){qr='data:image/png;base64,'+base64Encode(bytes);error='';});
  }catch(_){if(mounted)setState(()=>error='Could not read QR image. Choose a PNG, JPG or WebP under 2 MB.');}
  finally{if(mounted)setState(()=>picking=false);}
 }
 void save(){
  final id=upi.text.trim(),n=name.text.trim(),a=int.tryParse(advance.text);
  if(n.length<2||n.length>80||a==null||a<1||a>99||(enabled&&id.isEmpty&&qr.isEmpty)||(enabled&&id.isNotEmpty&&!RegExp(r'^[A-Za-z0-9._-]{2,100}@[A-Za-z0-9._-]{2,50}$').hasMatch(id))){setState(()=>error='Check merchant name, UPI ID, QR and advance percentage.');return;}
  Navigator.pop(context,{'gateway_key':str(widget.initial['gateway_key']),'upi_id':enabled?id:'','merchant_name':n,'advance_percent':a,'qr':enabled?qr:'','remove_qr':!enabled||qr.isEmpty,'allow_offline':payLater});
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('UPI payment settings')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
  SwitchListTile(value:payLater,onChanged:(v)=>setState(()=>payLater=v),title:const Text('Allow pay later')),
  SwitchListTile(value:enabled,onChanged:(v)=>setState(()=>enabled=v),title:const Text('Accept direct UPI payments'),subtitle:const Text('No automatic bank confirmation. Disabling clears the saved UPI ID and QR for new payments.')),
  TextField(controller:name,decoration:const InputDecoration(labelText:'Merchant name')),
  TextField(controller:upi,enabled:enabled,decoration:const InputDecoration(labelText:'UPI ID')),
  TextField(controller:advance,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Advance percentage')),
  if(enabled)...[
   if(qr.isNotEmpty)Image.memory(base64Decode(qr.split(',').last),height:200,errorBuilder:(_,__,___)=>const Text('QR preview unavailable')),
   OutlinedButton.icon(onPressed:picking?null:pick,icon:const Icon(Icons.qr_code),label:const Text('Upload payment QR')),
   if(qr.isNotEmpty)TextButton(onPressed:()=>setState(()=>qr=''),child:const Text('Remove QR')),
   const Text('Use only your own payment QR. Check that the displayed beneficiary matches your bank account.')
  ],
  if(error.isNotEmpty)Text(error),
  FilledButton(onPressed:picking?null:save,child:const Text('Save payment settings'))
 ])));
}
