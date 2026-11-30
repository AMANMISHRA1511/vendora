import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'api.dart';
import 'design.dart';
class FieldSpec{
 final String key,label;final bool secret;final TextInputType? keyboard;
 const FieldSpec(this.key,this.label,{this.secret=false,this.keyboard});
}
class FieldsPage extends StatefulWidget{
 final String title;final List<FieldSpec> fields;final Json initial;final String button;
 const FieldsPage({super.key,required this.title,required this.fields,this.initial=const {},this.button='Continue'});
 @override State<FieldsPage> createState()=>_FieldsPageState();
}
class _FieldsPageState extends State<FieldsPage>{
 final key=GlobalKey<FormState>();late final Map<String,TextEditingController> controls;
 @override void initState(){super.initState();controls={for(final f in widget.fields)f.key:TextEditingController(text:str(widget.initial[f.key]))};}
 @override void dispose(){for(final c in controls.values){c.dispose();}super.dispose();}
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.title)),body:SafeArea(child:Form(key:key,child:ListView(padding:const EdgeInsets.all(18),children:[
 for(final f in widget.fields)Padding(padding:const EdgeInsets.only(bottom:13),child:TextFormField(controller:controls[f.key],obscureText:f.secret,enableSuggestions:!f.secret,autocorrect:!f.secret,keyboardType:f.keyboard,decoration:InputDecoration(labelText:f.label),validator:(v){if((v??'').trim().isEmpty&&!['notes','bio','upi_id','gateway_key'].contains(f.key))return 'Required';if(f.key=='password'&&(v??'').length<8)return 'Use at least 8 characters';return null;})),
 FilledButton(onPressed:(){if(key.currentState!.validate())Navigator.pop(context,{for(final f in widget.fields)f.key:f.secret?controls[f.key]!.text:controls[f.key]!.text.trim()});},child:Text(widget.button))
 ]))));
}
class VerificationPage extends StatefulWidget{
 final Json setup;final Future<void> Function(Json) onRegister;
 const VerificationPage({super.key,required this.setup,required this.onRegister});
 @override State<VerificationPage> createState()=>_VerificationPageState();
}
class _VerificationPageState extends State<VerificationPage>{
 bool consent=false,busy=false;String error='';final key=GlobalKey<FormState>();
 static const fields=[FieldSpec('name','Full legal name'),FieldSpec('email','Email'),FieldSpec('phone','Mobile number'),FieldSpec('verification_receipt','Signed verification receipt',secret:true),FieldSpec('city','Service city / area'),FieldSpec('specialty','Puja specialties'),FieldSpec('price','Appointment fee (whole rupees)'),FieldSpec('password','Create password',secret:true),FieldSpec('setup_token','Private setup invitation',secret:true)];
 late final controls={for(final f in fields)f.key:TextEditingController()};
 @override void dispose(){for(final c in controls.values){c.dispose();}super.dispose();}
 Widget field(FieldSpec f)=>Padding(padding:const EdgeInsets.only(bottom:12),child:TextFormField(controller:controls[f.key],obscureText:f.secret,enableSuggestions:!f.secret,autocorrect:!f.secret,decoration:InputDecoration(labelText:f.label),validator:(v){
 if(v==null||v.trim().isEmpty)return 'Required';
 if(f.key=='password'&&v.length<12)return 'Use at least 12 characters';
 if(f.key=='price'&&(int.tryParse(v)??0)<1)return 'Enter a valid fee';
 if(f.key=='verification_receipt'&&(v.length>4096||!RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$').hasMatch(v)))return 'Signed receipt required';
 return null;}));
 Future<void> submit()async{if(busy||!consent||verifierUri(widget.setup)==null||!key.currentState!.validate())return;setState((){busy=true;error='';});try{await widget.onRegister({for(final f in fields)f.key:f.key=='price'?int.parse(controls[f.key]!.text):f.secret?controls[f.key]!.text:controls[f.key]!.text.trim()});if(mounted)Navigator.pop(context,true);}catch(_){if(mounted)setState(()=>error='Verification or registration could not be completed. Check your signed receipt and invitation.');}finally{if(mounted)setState(()=>busy=false);}}
 @override Widget build(BuildContext context){final uri=verifierUri(widget.setup);return Scaffold(appBar:AppBar(title:const Text('Pandit Ji registration')),body:SafeArea(child:Form(key:key,child:ListView(padding:const EdgeInsets.all(18),children:[
 const Icon(Icons.verified_user_outlined,size:51,color:maroon),
 const SectionTitle('Verify your identity'),const Text('Create your private Pandit account. Verification is required for activation.'),
 const Card(child:ListTile(leading:Icon(Icons.credit_card),title:Text('PAN card'),subtitle:Text('Authorized PAN and legal-name verification.'))),
 const Card(child:ListTile(leading:Icon(Icons.fingerprint),title:Text('Aadhaar or alternate identity'),subtitle:Text('Consent-based Aadhaar offline check, passport, driving licence or voter ID.'))),
 if(uri==null)const EmptyPanel('Registration is unavailable until an authorized verification provider and private invitation are configured. Do not submit real documents here.',icon:Icons.lock_outline),
 if(uri!=null)...[
 const SectionTitle('Personal details'),for(final f in fields.take(3))field(f),
 const SectionTitle('Identity verification'),
 CheckboxListTile(value:consent,onChanged:busy?null:(v)=>setState(()=>consent=v??false),title:const Text('I choose to continue to identity verification'),subtitle:const Text('The authorized provider explains its privacy notice and alternatives. Vedora receives a signed result, not your document numbers or images.')),
 FilledButton.icon(onPressed:consent&&!busy?()async{try{if(!await launchUrl(uri,mode:LaunchMode.externalApplication))throw Exception();}catch(_){if(mounted)setState(()=>error='Could not open the verification provider.');}}:null,icon:const Icon(Icons.open_in_new),label:const Text('Open secure verification')),
 const SizedBox(height:12),field(fields[3]),const SectionTitle('Business details'),for(final f in fields.skip(4))field(f),
 FilledButton(onPressed:consent&&!busy?submit:null,child:Text(busy?'Verifying…':'Verify & register')),
 ],if(error.isNotEmpty)Text(error,style:const TextStyle(color:maroon)),
 const SizedBox(height:10),const Text('Never share Aadhaar OTPs or full document numbers in chat.')
 ]))));}
}
