import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:record/record.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:file_picker/file_picker.dart';
import 'api.dart';

class VedoraCall extends StatefulWidget {
 final Api api;
 final String chatId,name,incomingId;
 final bool video;
 static bool active=false;
 const VedoraCall({super.key,required this.api,required this.chatId,required this.name,required this.video,this.incomingId=''});
 static Future<void> open(BuildContext context,{required Api api,required String chatId,required String name,required bool video,String incomingId=''})async{
  if(active||!context.mounted)return;
  active=true;
  try{await Navigator.of(context,rootNavigator:true).push<void>(MaterialPageRoute(builder:(_)=>VedoraCall(api:api,chatId:chatId,name:name,video:video,incomingId:incomingId)));}
  finally{active=false;}
 }
 @override State<VedoraCall> createState()=>_VedoraCallState();
}
class _VedoraCallState extends State<VedoraCall> with WidgetsBindingObserver{
 final localView=RTCVideoRenderer(),remoteView=RTCVideoRenderer();
 final ringtone=AudioPlayer();
 Directory? ringtoneDir;
 bool ringing=false;
 Future<void> ring()async{
  if(!incoming||closing||busy||ringing)return;
  ringing=true;
  try{
   final dir=await (await getTemporaryDirectory()).createTemp('vedora-ring-');
   ringtoneDir=dir;
   if(!ringing||closing||!mounted){await dir.delete(recursive:true);return;}
   // Generate a short audible two-tone cadence locally, without external media.
   const rate=16000, samples=rate*3;
   final bytes=ByteData(44+samples*2);
   void tag(int offset,String value){for(var i=0;i<value.length;i++){bytes.setUint8(offset+i,value.codeUnitAt(i));}}
   tag(0,'RIFF');bytes.setUint32(4,36+samples*2,Endian.little);tag(8,'WAVE');tag(12,'fmt ');bytes.setUint32(16,16,Endian.little);bytes.setUint16(20,1,Endian.little);bytes.setUint16(22,1,Endian.little);bytes.setUint32(24,rate,Endian.little);bytes.setUint32(28,rate*2,Endian.little);bytes.setUint16(32,2,Endian.little);bytes.setUint16(34,16,Endian.little);tag(36,'data');bytes.setUint32(40,samples*2,Endian.little);
   for(var i=0;i<samples;i++){final t=i/rate;final tone=t<0.4||(t>=0.55&&t<0.95);final v=tone?(7000*(sin(2*pi*440*t)+sin(2*pi*480*t))).round():0;bytes.setInt16(44+i*2,v,Endian.little);}
   final file=await File('${dir.path}/ring.wav').writeAsBytes(bytes.buffer.asUint8List());
   if(!ringing||closing||!mounted)return;
   await ringtone.setFilePath(file.path);if(!ringing||closing||!mounted)return;
   await ringtone.setLoopMode(LoopMode.one);if(ringing&&!closing&&mounted)unawaited(ringtone.play().catchError((Object _){}));
  }catch(_){ringing=false;}
 }
 Future<void> stopRing()async{ringing=false;try{await ringtone.stop();}catch(_){}}
 RTCPeerConnection? pc;
 MediaStream? local;
 Timer? polling,clock;
 DateTime? connectedAt,signaledAt,disconnectedAt;
 String callId='',status='',error='',stage='initialization';
 bool busy=false,closing=false,fetching=false,remoteApplied=false,muted=false,speaker=false,camera=true,renderersReady=false;
 int seconds=0;
 bool get incoming=>widget.incomingId.isNotEmpty;
 String get endpoint=>'/calls/'+Uri.encodeComponent(callId);
 @override void initState(){
  super.initState();WidgetsBinding.instance.addObserver(this);
  callId=widget.incomingId;status=incoming?'Incoming call':'Preparing call';
  if(!incoming){WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)start();});}
  else{unawaited(ring());polling=Timer.periodic(const Duration(seconds:2),(_)=>poll());poll();}
 }
 Future<void> prepare()async{
  stage='network configuration';
  final cfg=object(await widget.api.call('/calls/config'));
  if(closing||!mounted)throw StateError('Call closed');
  if(widget.video){await localView.initialize();await remoteView.initialize();renderersReady=true;}
  stage='peer connection';
  final conn=await createPeerConnection({'iceServers':cfg['iceServers'],'sdpSemantics':'unified-plan'});
  if(closing||!mounted){await conn.close();await conn.dispose();throw StateError('Call closed');}
  pc=conn;
  conn.onTrack=(event){if(mounted&&!closing&&widget.video&&event.streams.isNotEmpty){remoteView.srcObject=event.streams.first;setState((){});}};
  conn.onConnectionState=(state){
   if(!mounted||closing)return;
   if(state==RTCPeerConnectionState.RTCPeerConnectionStateConnected){
    connectedAt??=DateTime.now();disconnectedAt=null;setState(()=>status='Connected');
    clock??=Timer.periodic(const Duration(seconds:1),(_){if(mounted)setState(()=>seconds=DateTime.now().difference(connectedAt!).inSeconds);});
   }else if(state==RTCPeerConnectionState.RTCPeerConnectionStateFailed){
    setState((){status='Connection failed';error='Could not connect media. Network relay may be required.';});unawaited(finish(closePage:false));
   }else if(state==RTCPeerConnectionState.RTCPeerConnectionStateDisconnected){disconnectedAt??=DateTime.now();setState(()=>status='Reconnecting media…');}
  };
  stage='microphone/camera permission and capture';
  final stream=await navigator.mediaDevices.getUserMedia({'audio':true,'video':widget.video?{'facingMode':'user','width':640,'height':480}:false});
  if(closing||!mounted){for(final t in stream.getTracks()){await t.stop();}await stream.dispose();throw StateError('Call closed');}
  local=stream;if(widget.video)localView.srcObject=stream;
  try{await Helper.setSpeakerphoneOn(widget.video);speaker=widget.video;}catch(_){}
  for(final track in stream.getTracks()){await conn.addTrack(track,stream);}
  if(mounted)setState((){});
 }
 Future<String> gather(RTCSessionDescription description)async{
  stage='ICE network candidate gathering';
  final conn=pc!;final complete=Completer<void>();
  conn.onIceGatheringState=(state){if(state==RTCIceGatheringState.RTCIceGatheringStateComplete&&!complete.isCompleted)complete.complete();};
  await conn.setLocalDescription(description);
  if(conn.iceGatheringState==RTCIceGatheringState.RTCIceGatheringStateComplete&&!complete.isCompleted)complete.complete();
  await complete.future.timeout(const Duration(seconds:12),onTimeout:(){});
  final sdp=(await conn.getLocalDescription())?.sdp;
  if(sdp==null||!sdp.contains('a=candidate:'))throw StateError('No usable network candidates. Check internet connection.');
  return sdp;
 }
 String normalized(String sdp)=>sdp.endsWith('\n')?sdp:sdp+'\r\n';
 Future<void> start()async{
  if(busy||closing)return;
  setState((){busy=true;error='';status=incoming?'Connecting…':'Preparing media…';});
  try{
   await stopRing();
   await prepare();
   if(incoming){
    final offer=object(await widget.api.call(endpoint));
    if(offer['state']!='ringing')throw StateError('Call is no longer ringing.');
    await pc!.setRemoteDescription(RTCSessionDescription(normalized(str(offer['offer'])),'offer'));
    final answer=await gather(await pc!.createAnswer());
    if(closing||!mounted)return;
    await widget.api.call(endpoint+'/answer',body:{'answer':answer});
    remoteApplied=true;signaledAt=DateTime.now();
    if(mounted&&connectedAt==null)setState(()=>status='Connecting media…');
   }else{
    final offer=await gather(await pc!.createOffer());
    if(closing||!mounted)return;
    stage='outgoing call signaling';
    final result=object(await widget.api.call('/chats/'+Uri.encodeComponent(widget.chatId)+'/calls',body:{'offer':offer,'video':widget.video}));
    callId=str(result['id']);
    if(closing||!mounted){await endSignal();return;}
    if(callId.isEmpty)throw StateError('No call ID returned');
    signaledAt=DateTime.now();if(connectedAt==null)setState(()=>status='Ringing…');
   }
   polling??=Timer.periodic(const Duration(seconds:2),(_)=>poll());
   await poll();
  }catch(e){if(mounted&&!closing){setState((){status='Call unavailable';error='$stage: $e';});await finish(closePage:false);}}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> poll()async{
  if(closing||fetching||callId.isEmpty||(!incoming&&busy&&signaledAt==null))return;
  fetching=true;
  try{
   final data=object(await widget.api.call(endpoint));
   if(!mounted||closing)return;
   final state=str(data['state']);
   if(state=='declined'||state=='ended'){
    setState(()=>status=state=='declined'?'Call declined':'Call ended');await finish(closePage:false);return;
   }
   if(!incoming&&state=='accepted'&&!remoteApplied&&pc!=null&&str(data['answer']).isNotEmpty){
    await pc!.setRemoteDescription(RTCSessionDescription(normalized(str(data['answer'])),'answer'));remoteApplied=true;signaledAt=DateTime.now();
    if(mounted&&connectedAt==null)setState(()=>status='Connecting media…');
   }
   if(disconnectedAt!=null&&DateTime.now().difference(disconnectedAt!).inSeconds>30){if(mounted)setState((){status='Connection lost';error='Media connection did not recover. Please call again.';});await finish(closePage:false);return;}
   if(signaledAt!=null&&connectedAt==null&&remoteApplied&&DateTime.now().difference(signaledAt!).inSeconds>35){
    if(mounted)setState((){status='Call could not connect';error='A network relay may be required.';});await finish(closePage:false);
   }
  }catch(_){if(mounted&&!closing&&signaledAt!=null&&DateTime.now().difference(signaledAt!).inSeconds>75&&connectedAt==null){setState(()=>status='Call timed out');await finish(closePage:false);}}
  finally{fetching=false;}
 }
 Future<void> endSignal()async{if(callId.isNotEmpty){try{await widget.api.call(endpoint+'/end',body:{});}catch(_){}}}
 Future<void> release()async{
  await stopRing();polling?.cancel();clock?.cancel();final stream=local;local=null;final conn=pc;pc=null;
  if(renderersReady){localView.srcObject=null;remoteView.srcObject=null;}
  if(stream!=null){for(final track in stream.getTracks()){try{await track.stop();}catch(_){}}await stream.dispose();}
  if(conn!=null){await conn.close();await conn.dispose();}
 }
 Future<void> finish({bool closePage=true})async{
  if(!closing){closing=true;await release();unawaited(endSignal());}
  if(!mounted)return;
  setState((){});
  if(closePage)Navigator.pop(context);
 }
 Future<void> toggleMic()async{final stream=local;if(stream==null)return;setState(()=>muted=!muted);for(final t in stream.getAudioTracks()){t.enabled=!muted;}}
 Future<void> toggleCamera()async{final stream=local;if(stream==null)return;setState(()=>camera=!camera);for(final t in stream.getVideoTracks()){t.enabled=camera;}}
 Future<void> toggleSpeaker()async{try{await Helper.setSpeakerphoneOn(!speaker);if(mounted)setState(()=>speaker=!speaker);}catch(e){if(mounted)setState(()=>error=e.toString());}}
 @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.detached||(state==AppLifecycleState.paused&&connectedAt!=null)){if(!closing){if(mounted)setState(()=>status='Call ended when app left foreground');unawaited(finish(closePage:false));}}}
 @override void dispose(){WidgetsBinding.instance.removeObserver(this);closing=true;unawaited(endSignal());unawaited(release().whenComplete(()async{if(renderersReady){await localView.dispose();await remoteView.dispose();}try{await ringtone.dispose();}catch(_){}try{await ringtoneDir?.delete(recursive:true);}catch(_){}}));super.dispose();}
 String get elapsed=>(seconds~/60).toString().padLeft(2,'0')+':'+(seconds%60).toString().padLeft(2,'0');
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(title:Text(widget.video?'Video call':'Voice call'),leading:IconButton(onPressed:()=>finish(),icon:const Icon(Icons.close))),
  body:SafeArea(child:Column(children:[
   Expanded(child:widget.video&&renderersReady&&local!=null&&!closing?Stack(fit:StackFit.expand,children:[RTCVideoView(remoteView,objectFit:RTCVideoViewObjectFit.RTCVideoViewObjectFitContain),Positioned(right:12,top:12,width:105,height:145,child:RTCVideoView(localView,mirror:true,objectFit:RTCVideoViewObjectFit.RTCVideoViewObjectFitCover))]):Center(child:Column(mainAxisSize:MainAxisSize.min,children:[const CircleAvatar(radius:52,child:Icon(Icons.person,size:62)),const SizedBox(height:20),Text(widget.name,style:Theme.of(context).textTheme.headlineSmall)]))),
   Text(status,style:Theme.of(context).textTheme.titleMedium),if(connectedAt!=null)Text(elapsed),if(error.isNotEmpty)Padding(padding:const EdgeInsets.all(12),child:Text(error,textAlign:TextAlign.center)),const SizedBox(height:18),
   if(incoming&&!busy&&!closing&&pc==null)Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[FilledButton.icon(onPressed:()=>finish(),icon:const Icon(Icons.call_end),label:const Text('Decline')),FilledButton.icon(onPressed:start,icon:const Icon(Icons.call),label:const Text('Accept'))])
   else if(closing)FilledButton(onPressed:()=>finish(),child:const Text('Close'))
   else Wrap(alignment:WrapAlignment.center,spacing:12,children:[
    IconButton.filledTonal(tooltip:muted?'Unmute':'Mute',onPressed:local==null?null:toggleMic,icon:Icon(muted?Icons.mic_off:Icons.mic)),
    IconButton.filledTonal(tooltip:'Speaker',onPressed:local==null?null:toggleSpeaker,icon:Icon(speaker?Icons.volume_up:Icons.hearing)),
    if(widget.video)IconButton.filledTonal(tooltip:camera?'Camera off':'Camera on',onPressed:local==null?null:toggleCamera,icon:Icon(camera?Icons.videocam:Icons.videocam_off)),
    FilledButton.icon(style:FilledButton.styleFrom(backgroundColor:Colors.red.shade700),onPressed:()=>finish(),icon:const Icon(Icons.call_end),label:const Text('End')),
   ]),const SizedBox(height:30),
  ])));
}

class VoiceComposer extends StatefulWidget{
 const VoiceComposer({super.key});
 @override State<VoiceComposer> createState()=>_VoiceComposerState();
}
class _VoiceComposerState extends State<VoiceComposer> with WidgetsBindingObserver{
 final recorder=AudioRecorder(),player=AudioPlayer();
 Directory? dir;String? path;Timer? limit;
 bool recording=false,busy=false,done=false;String error='';
 @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);}
 Future<void> start()async{
  setState(()=>busy=true);
  try{
   if(!await recorder.hasPermission())throw StateError('Allow microphone access to record.');
   if(!mounted)return;
   await player.stop();
   dir??=await (await getTemporaryDirectory()).createTemp('vedora-voice-');
   path=dir!.path+'/voice.m4a';
   await recorder.start(const RecordConfig(encoder:AudioEncoder.aacLc,bitRate:64000,numChannels:1,sampleRate:32000),path:path!);
   if(!mounted){await recorder.cancel();return;}
   setState((){recording=true;done=false;error='';});limit=Timer(const Duration(seconds:90),()=>stop());
  }catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> stop()async{
  if(!recording||busy)return;
  setState(()=>busy=true);limit?.cancel();
  try{path=await recorder.stop();if(path==null)throw StateError('Recording was not saved.');await player.setFilePath(path!);if(mounted)setState(()=>done=true);}
  catch(e){if(mounted)setState(()=>error=e.toString());}
  finally{if(mounted)setState((){recording=false;busy=false;});}
 }
 Future<void> send()async{
  if(!done||path==null||busy)return;
  setState(()=>busy=true);
  try{final b=await File(path!).readAsBytes();if(b.isEmpty||b.length>5*1024*1024)throw StateError('Invalid voice note size.');if(mounted)Navigator.pop(context,b);}
  catch(e){if(mounted)setState(()=>error=e.toString());}
  finally{if(mounted)setState(()=>busy=false);}
 }
 @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.paused&&recording&&!busy)unawaited(stop());}
 Future<void> cleanup()async{try{await recorder.dispose();}catch(_){}try{await player.dispose();}catch(_){}try{await dir?.delete(recursive:true);}catch(_){}}
 @override void dispose(){WidgetsBinding.instance.removeObserver(this);limit?.cancel();unawaited(cleanup());super.dispose();}
 @override Widget build(BuildContext context)=>AlertDialog(title:const Text('Voice message'),content:Column(mainAxisSize:MainAxisSize.min,children:[
  Icon(recording?Icons.mic:Icons.graphic_eq,size:48),Text(recording?'Recording… (maximum 90 seconds)':done?'Preview before sending':'Tap to record'),
  if(error.isNotEmpty)Text(error),
  if(recording)FilledButton.icon(onPressed:busy?null:stop,icon:const Icon(Icons.stop),label:const Text('Stop'))
  else FilledButton.icon(onPressed:busy?null:start,icon:const Icon(Icons.mic),label:Text(done?'Record again':'Record')),
  if(done&&!recording)StreamBuilder<bool>(stream:player.playingStream,builder:(ctx,s)=>OutlinedButton.icon(onPressed:busy?null:()async{try{if(player.playing){await player.pause();}else{await player.seek(Duration.zero);unawaited(player.play());}}catch(e){if(mounted)setState(()=>error=e.toString());}},icon:Icon(s.data==true?Icons.pause:Icons.play_arrow),label:Text(s.data==true?'Pause':'Preview'))),
 ]),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:done&&!recording&&!busy?send:null,child:const Text('Send'))]);
}

class AttachmentViewer extends StatefulWidget{
 final Uint8List bytes;final String name,mime;
 const AttachmentViewer({super.key,required this.bytes,required this.name,required this.mime});
 @override State<AttachmentViewer> createState()=>_AttachmentViewerState();
}
class _AttachmentViewerState extends State<AttachmentViewer>{
 final player=AudioPlayer();Directory? temp;bool ready=false,saving=false;String error='';
 bool get audio=>widget.mime=='audio/mp4';
 @override void initState(){super.initState();if(audio)prepare();}
 Future<void> prepare()async{try{final d=await(await getTemporaryDirectory()).createTemp('vedora-play-');if(!mounted){await d.delete(recursive:true);return;}temp=d;final f=await File(d.path+'/note.m4a').writeAsBytes(widget.bytes);await player.setFilePath(f.path);if(mounted)setState(()=>ready=true);}catch(e){if(mounted)setState(()=>error=e.toString());}}
 Future<void> save()async{setState(()=>saving=true);try{final path=await FilePicker.platform.saveFile(fileName:widget.name,bytes:widget.bytes);if(mounted&&path!=null)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('File saved')));}catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>saving=false);}}
 Future<void> cleanup()async{try{await player.dispose();}catch(_){}try{await temp?.delete(recursive:true);}catch(_){}}
 @override void dispose(){unawaited(cleanup());super.dispose();}
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.name),actions:[IconButton(tooltip:'Save file',onPressed:saving?null:save,icon:const Icon(Icons.download))]),body:SafeArea(child:Column(children:[if(error.isNotEmpty)Text(error),Expanded(child:widget.mime.startsWith('image/')?Center(child:InteractiveViewer(child:Image.memory(widget.bytes,fit:BoxFit.contain))):widget.mime=='application/pdf'?PdfViewer.data(widget.bytes,sourceName:widget.name):audio?Center(child:Column(mainAxisSize:MainAxisSize.min,children:[const Icon(Icons.graphic_eq,size:72),const SizedBox(height:16),StreamBuilder<bool>(stream:player.playingStream,builder:(ctx,s)=>FilledButton.icon(onPressed:!ready?null:()async{try{if(player.playing){await player.pause();}else{await player.seek(Duration.zero);unawaited(player.play());}}catch(e){if(mounted)setState(()=>error=e.toString());}},icon:Icon(s.data==true?Icons.pause:Icons.play_arrow),label:Text(s.data==true?'Pause':'Play voice message')))])):const Center(child:Text('Save the document to open it.')))])));
}
