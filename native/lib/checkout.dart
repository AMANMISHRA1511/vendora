import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'api.dart';
import 'design.dart';
import 'forms.dart';

class BookingPage extends StatefulWidget{
 final Api api;final Json pandit,config;final String ceremony;
 const BookingPage({super.key,required this.api,required this.pandit,required this.ceremony,required this.config});
 @override State<BookingPage> createState()=>_BookingPageState();
}
class _BookingPageState extends State<BookingPage>{
 List<Json> slots=[];String selectedDate='',selectedId='',error='';bool loading=false,disposed=false,queued=false;
 late final LiveFeed feed;
 String get path=>'/pandits/'+Uri.encodeComponent(str(widget.pandit['id']))+'/slots';
 List<String> get days=>slots.map((s)=>day(s['start'])).where((d)=>d.isNotEmpty).toSet().toList()..sort();
 Json? get selected{for(final s in slots){if(str(s['id'])==selectedId)return s;}return null;}
 @override void initState(){super.initState();feed=LiveFeed(widget.api,refresh,(_){ });refresh();feed.start();}
 @override void dispose(){disposed=true;feed.stop();super.dispose();}
 Future<void> refresh()async{
  if(disposed)return;
  if(loading){queued=true;return;}
  setState(()=>loading=true);
  try{final fresh=records(await widget.api.call(path));if(!mounted)return;setState((){
   slots=fresh;error='';
   if(!days.contains(selectedDate))selectedDate=days.isEmpty?'':days.first;
   if(!slots.any((s)=>s['id']==selectedId&&day(s['start'])==selectedDate))selectedId='';
  });}catch(e){if(mounted)setState(()=>error=e.toString());}
  finally{if(mounted&&!disposed){setState(()=>loading=false);if(queued){queued=false;refresh();}}}
 }
 Future<void> details()async{
  final s=selected;if(s==null)return;
  final d=await Navigator.push<Json>(context,MaterialPageRoute(builder:(_)=>const FieldsPage(title:'Ceremony details',fields:[FieldSpec('venue','Full puja address'),FieldSpec('notes','Special instructions (optional)')],button:'Review booking')));
  if(d==null||!mounted)return;
  try{
   final free=records(await widget.api.call(path));
   if(!mounted)return;
   if(!free.any((r)=>r['id']==s['id'])){setState(()=>error='That slot is no longer available. Choose another time.');await refresh();return;}
   final result=await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>CheckoutPage(api:widget.api,config:widget.config,title:widget.ceremony,total:(widget.pandit['price'] as num).toInt(),subtitle:stamp(s['start'])+'\n'+str(d['venue']),payload:{...d,'kind':'appointment','slot_id':s['id'],'ceremony':widget.ceremony,'expected_total':widget.pandit['price']})));
   if(result==true&&mounted)Navigator.pop(context,true);
  }catch(e){if(mounted)setState(()=>error=e.toString());}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Book a puja')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
  const Text('1  Ceremony     2  Date & time     3  Details     4  Payment',style:TextStyle(color:maroon,fontSize:11,fontWeight:FontWeight.bold)),
  const SizedBox(height:12),Card(child:ListTile(leading:const Icon(Icons.event_note,color:maroon),title:Text(widget.ceremony),subtitle:Text(str(widget.pandit['name'])),trailing:Text(money(widget.pandit['price'])))),
  const SectionTitle('Select date'),if(loading)const LinearProgressIndicator(),if(error.isNotEmpty)EmptyPanel(error),
  if(days.isEmpty&&!loading)const EmptyPanel('No appointment dates are available.'),
  Wrap(spacing:8,runSpacing:8,children:[for(final d in days)ChoiceChip(label:Text(d),selected:d==selectedDate,onSelected:(_){setState((){selectedDate=d;selectedId='';});})]),
  const SectionTitle('Available times · IST'),
  Wrap(spacing:8,runSpacing:8,children:[for(final s in slots.where((s)=>day(s['start'])==selectedDate))ChoiceChip(label:Text(stamp(s['start']).substring(11)),selected:s['id']==selectedId,onSelected:(_){setState(()=>selectedId=str(s['id']));})]),
  if(slots.isEmpty&&!loading)const EmptyPanel('The owner has not added any free time slots.'),
  const SizedBox(height:18),const Text('The server checks availability again at confirmation. Selecting a time does not hold it yet.'),
  const SizedBox(height:12),FilledButton(onPressed:selected==null||loading?null:details,child:const Text('Continue to details')),
  TextButton(onPressed:refresh,child:const Text('Refresh availability')),
 ])));
}
class CheckoutPage extends StatefulWidget{
 final Api api;final Json config,payload;final String title,subtitle;final int total;final String? existingOrder;
 const CheckoutPage({super.key,required this.api,required this.config,required this.title,required this.total,required this.payload,this.subtitle='',this.existingOrder});
 @override State<CheckoutPage> createState()=>_CheckoutPageState();
}
class _CheckoutPageState extends State<CheckoutPage>{
 String mode='',choice='full',error='',resultId='',status='';bool busy=false,attempted=false,notify=false;
 Json manual={},details={};
 Razorpay? gateway;
 List<String> get modes=>paymentModes(widget.config).where((m)=>widget.existingOrder==null||m!='offline').toList();
 String methodLabel(String m)=>m=='online'?'Razorpay · UPI, card, net banking':m=='manual'?'Direct UPI · bank verification':'Pay later / on service';
 @override void initState(){
  super.initState();if(modes.isNotEmpty)mode=modes.first;
  if(widget.existingOrder!=null){resultId=widget.existingOrder!;busy=true;restorePayment();}
 }
 Future<void> restorePayment()async{
  try{
   await refreshOrder();
   if(!mounted)return;
   final active=records(details['payments']).where((p)=>['pending','creating','review'].contains(p['status']));
   setState((){attempted=active.isNotEmpty;if(attempted&&active.first['method']=='manual'&&active.first['status']=='pending')manual=active.first;});
  }catch(_){if(mounted)setState((){attempted=true;error='Could not load your payment. Reopen the order to retry.';});}
  finally{if(mounted)setState(()=>busy=false);}
 }
 @override void dispose(){gateway?.clear();super.dispose();}
 Future<void> refreshOrder()async{
  if(resultId.isEmpty)return;
  final r=object(await widget.api.call('/orders/'+Uri.encodeComponent(resultId)));
  if(mounted)setState((){details=r;status=str(r['status'],'pending');});
 }
 Future<void> submit()async{
  if(busy||attempted||!modes.contains(mode))return;
  setState((){busy=true;attempted=true;error='';});
  try{
   final r=object(await widget.api.call(widget.existingOrder==null?'/orders':'/orders/'+Uri.encodeComponent(widget.existingOrder!)+'/pay',body:widget.existingOrder==null?{...widget.payload,'mode':mode,'payment_choice':choice,'notify':notify}:{'mode':mode}));
   if(!mounted)return;
   resultId=str(r['id'],widget.existingOrder??'');if(resultId.isEmpty)throw StateError('Order reference not returned. Check your account.');
   setState((){status=str(r['status'],'pending');manual=object(r['manual']);});
   final options=object(r['checkout']);
   if(options.isNotEmpty){
    if(!str(options['key']).startsWith('rzp_live_'))throw StateError('A live payment gateway is required.');
    final g=Razorpay();gateway=g;
    g.on(Razorpay.EVENT_PAYMENT_SUCCESS,(PaymentSuccessResponse response){verify(response);});
    g.on(Razorpay.EVENT_PAYMENT_ERROR,(PaymentFailureResponse response){if(mounted)setState(()=>error='Payment not confirmed. Check your order before paying again.');});
    g.on(Razorpay.EVENT_EXTERNAL_WALLET,(ExternalWalletResponse response){if(mounted)setState(()=>error='External wallet selected. Check the server payment status.');});
    g.open(options);
   }
   if(options.isEmpty)await refreshOrder();
  }catch(e){if(mounted)setState(()=>error=e.toString());}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> verify(PaymentSuccessResponse r)async{
  if(!mounted||resultId.isEmpty)return;
  setState(()=>busy=true);
  try{
   final d=object(await widget.api.call('/orders/'+Uri.encodeComponent(resultId)+'/verify',body:{'razorpay_payment_id':r.paymentId,'razorpay_order_id':r.orderId,'razorpay_signature':r.signature}));
   if(mounted)setState((){details=d;status=str(d['status'],'pending');error='';});
  }catch(_){if(mounted)setState(()=>error='Payment verification is pending. Check your order; do not pay twice.');}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> manualReference()async{
  final d=await Navigator.push<Json>(context,MaterialPageRoute(builder:(_)=>const FieldsPage(title:'Submit UPI payment reference',fields:[FieldSpec('reference','Bank transaction reference / UTR')],button:'Submit for verification')));
  if(d==null||!mounted)return;
  setState(()=>busy=true);
  try{
   final r=object(await widget.api.call('/orders/'+Uri.encodeComponent(resultId)+'/manual/'+Uri.encodeComponent(str(manual['id'])),body:d));
   if(mounted)setState((){details=r;status=str(r['status'],'pending');manual={};error='Reference submitted. Payment awaits bank verification.';});
  }catch(e){if(mounted)setState(()=>error=e.toString());}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Widget qr(){try{final raw=str(manual['qr']);if(!raw.startsWith('data:image/png;base64,'))return const SizedBox.shrink();final bytes=base64Decode(raw.split(',').last);if(bytes.length>2000000)return const SizedBox.shrink();return Center(child:Image.memory(bytes,width:200,height:200,fit:BoxFit.contain));}catch(_){return const SizedBox.shrink();}}
 Future<void> openUpi()async{
  final uri=Uri(scheme:'upi',host:'pay',queryParameters:{'pa':str(manual['upi_id']),'pn':str(manual['merchant_name']),'am':((manual['amount'] as num)/100).toStringAsFixed(2),'cu':'INR'});
  try{if(!await launchUrl(uri,mode:LaunchMode.externalApplication))throw Exception();}catch(_){if(mounted)setState(()=>error='No compatible UPI application found. Use the merchant QR or UPI ID.');}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Review & payment')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
  SectionTitle(widget.title),if(widget.subtitle.isNotEmpty)Text(widget.subtitle),
  Card(child:ListTile(title:const Text('Total amount'),trailing:Text(money(widget.total),style:const TextStyle(color:maroon,fontSize:22,fontWeight:FontWeight.bold)))),
  if(!attempted)...[
   const SectionTitle('Payment method'),
   if(modes.isEmpty)const EmptyPanel('No payment method is enabled. Production checkout is unavailable.'),
   for(final m in modes)RadioListTile<String>(value:m,groupValue:mode,onChanged:(v)=>setState(()=>mode=v??''),title:Text(methodLabel(m))),
   if(mode!='offline'&&mode.isNotEmpty&&widget.existingOrder==null)DropdownButtonFormField<String>(initialValue:choice,decoration:const InputDecoration(labelText:'Payment amount'),items:[const DropdownMenuItem(value:'full',child:Text('Full payment')),DropdownMenuItem(value:'advance',child:Text('Advance ('+str(widget.config['advance_percent'])+'%)'))],onChanged:(v)=>setState(()=>choice=v??'full')),
   const Text('Booking updates appear in your free Vedora notification inbox. WhatsApp sharing is optional.'),
   const Text('Only the server can confirm a payment. An order can remain pending until its payment is verified.'),
   const SizedBox(height:14),FilledButton(onPressed:modes.isEmpty||busy?null:submit,child:const Text('Confirm & continue')),
  ],
  if(busy)const LinearProgressIndicator(),
  if(error.isNotEmpty)EmptyPanel(error,icon:Icons.info_outline),
  if(resultId.isNotEmpty)...[
   const SectionTitle('Order status'),Text('Reference: '+resultId),Text('Status: '+status),
   if(details.isNotEmpty)Text('Payment: '+str(details['payment_status'])+' · Paid '+money(details['paid'])+' · Balance '+money(details['balance'])),
   if(manual.isNotEmpty)...[
    const SectionTitle('Pay via UPI'),Text('Amount: '+money(manual['amount'])),
    if(str(manual['upi_id']).isNotEmpty)...[SelectableText(str(manual['upi_id'])),FilledButton(onPressed:openUpi,child:const Text('Open UPI app'))],
    qr(),const Text('Payment is not confirmed until the owner checks the bank transaction.'),
    FilledButton(onPressed:busy?null:manualReference,child:const Text('Submit bank reference')),
   ],
   OutlinedButton(onPressed:busy?null:()async{try{await refreshOrder();}catch(e){if(mounted)setState(()=>error=e.toString());}},child:const Text('Refresh order status')),
  ],
  if(status=='confirmed'&&resultId.isNotEmpty)OutlinedButton.icon(onPressed:()async{final message='Vedora booking confirmed. Reference: '+resultId+'\n'+widget.title+'\n'+widget.subtitle;try{if(!await launchUrl(Uri.https('wa.me','/',{'text':message}),mode:LaunchMode.externalApplication))throw Exception();}catch(_){if(mounted)setState(()=>error='WhatsApp could not be opened.');}},icon:const Icon(Icons.share),label:const Text('Share confirmation on WhatsApp')),
  if(attempted)FilledButton(onPressed:busy?null:()=>Navigator.pop(context,true),child:const Text('View my orders')),
 ])));
}
