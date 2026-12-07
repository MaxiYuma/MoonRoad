import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'main.dart' show SetupHeroPanel;

void main() => runApp(const UninstallApp());

class UninstallApp extends StatefulWidget {
  const UninstallApp({super.key});
  @override
  State<UninstallApp> createState() => _UninstallAppState();
}

class _UninstallAppState extends State<UninstallApp> {
  static const channel = MethodChannel('moonroad/setup_window');
  bool english = false, purge = false, busy = false, removed = false;
  bool attempted = false, clientRunning = false;
  int? error;
  String t(String ru, String en) => english ? en : ru;
  Future<void> closeWindow() async {
    if (!busy) await channel.invokeMethod<void>('closeSetupWindow');
  }
  Future<void> remove() async {
    if (busy || removed || attempted) return;
    setState(() { busy = true; error = null; clientRunning = false; });
    var locked = false;
    var started = false;
    try {
      await channel.invokeMethod<void>('setCloseBlocked', true);
      locked = true;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final result = await channel.invokeMapMethod<String, dynamic>('startRemovalEngine', {'purge': purge, 'english': english});
      if (result?['started'] != true) {
        if (mounted) setState(() {
          // A preflight refusal is not an attempted removal. It is safe to
          // recheck after the user exits the client; keep the purge choice.
          clientRunning = result?['clientRunning'] == true;
          if (!clientRunning) error = result?['error'] as int? ?? 1;
        });
        return;
      }
      started = true;
      while (true) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        final state = await channel.invokeMapMethod<String, dynamic>('pollInstallEngine');
        if (state?['running'] == true) continue;
        if (mounted) setState(() {
          attempted = true;
          removed = state?['verified'] == true && state?['exitCode'] == 0;
          if (!removed) error = state?['exitCode'] as int? ?? 1;
        });
        break;
      }
    } catch (_) {
      if (mounted) setState(() { attempted = started; error = 1; });
    } finally {
      if (locked) { try { await channel.invokeMethod<void>('setCloseBlocked', false); } catch (_) {} }
      if (mounted) setState(() => busy = false);
    }
  }
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xff8799f4), brightness: Brightness.dark).copyWith(primary: const Color(0xffa9b8ff), onPrimary: const Color(0xff18213d), surface: const Color(0xff0c101b), onSurface: const Color(0xffe8edff));
    const muted = Color(0xff9ba8c1);
    return MaterialApp(debugShowCheckedModeBanner: false, title: 'MoonRoad', theme: ThemeData(useMaterial3: true, colorScheme: scheme, scaffoldBackgroundColor: scheme.surface, visualDensity: VisualDensity.compact, filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(0,42), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9))))), home: Builder(builder: (context) => Scaffold(body: SafeArea(child: LayoutBuilder(builder: (context, c) {
      final hero = SetupHeroPanel(subtitle: t('Твой путь в интернет','Your connection. Your journey.'), version: '1.0.1');
      final content = Column(children: [Padding(padding: const EdgeInsets.fromLTRB(20,6,12,4), child: Row(children: [const Spacer(),TextButton(onPressed: busy ? null : () => setState(() => english = !english),child: Text(english ? 'EN':'RU'))])),Expanded(child: LayoutBuilder(builder: (context,inner) => SingleChildScrollView(padding: const EdgeInsets.all(24), child: ConstrainedBox(constraints: BoxConstraints(minHeight: (inner.maxHeight-48).clamp(0.0,double.infinity).toDouble()), child: Column(mainAxisAlignment: MainAxisAlignment.center,crossAxisAlignment: CrossAxisAlignment.stretch,children: [
        if (busy) ...[Text(t('Удаление MoonRoad','Uninstalling MoonRoad'),style: Theme.of(context).textTheme.titleLarge),const SizedBox(height:16),const LinearProgressIndicator(),const SizedBox(height:12),Text(t('Пожалуйста, не закрывайте окно.','Please keep this window open.'),style: const TextStyle(color: muted))]
        else if (removed) ...[const Icon(Icons.check_circle_outline_rounded,size:48,color:Color(0xff79d5bb)),const SizedBox(height:12),Text(t('MoonRoad удалён','MoonRoad uninstalled'),textAlign:TextAlign.center,style:Theme.of(context).textTheme.titleLarge),const SizedBox(height:12),FilledButton(onPressed:closeWindow,child:Text(t('Закрыть','Close')))]
        else if (attempted) ...[Icon(Icons.error_outline,size:48,color:scheme.error),const SizedBox(height:12),Text(t('Удаление не завершено','Uninstall did not complete'),style:Theme.of(context).textTheme.titleLarge),const SizedBox(height:8),Text(t('Не повторяйте удаление до проверки журнала.','Review the log before retrying.')),Text('${t('Код завершения','Exit code')}: $error'),const SizedBox(height:12),FilledButton(onPressed:closeWindow,child:Text(t('Закрыть','Close')))]
        else ...[Text(t('Удаление MoonRoad','Uninstall MoonRoad'),style:Theme.of(context).textTheme.titleLarge),const SizedBox(height:12),Text(t('Приложение и его компоненты будут удалены с компьютера.','The app and its components will be removed from your computer.')),const SizedBox(height:12),CheckboxListTile(key:const Key('purgeData'),contentPadding:EdgeInsets.zero,value:purge,onChanged:(v)=>setState(()=>purge=v??false),title:Text(t('Удалить настройки','Remove settings'))),Text(purge?t('Настройки, профили и подписки будут удалены.','Settings, profiles and subscriptions will be removed.'):t('Настройки, профили и подписки сохранятся.','Settings, profiles and subscriptions will be kept.'),style:const TextStyle(color:muted)),if(clientRunning)...[
          const SizedBox(height:12),
          Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Icon(Icons.info_outline,color:scheme.primary,size:20),
            const SizedBox(width:8),
            Expanded(child:Text(t('VPN-клиент запущен. Отключите VPN и выйдите из приложения через трей. Затем повторите удаление.','The VPN client is running. Disconnect the VPN and exit the app via the system tray. Then retry uninstalling.'),key:const Key('clientRunningNotice'),style:TextStyle(color:scheme.primary))),
          ]),
        ]else if(error!=null)...[const SizedBox(height:8),Text('${t('Не удалось начать удаление','Unable to start removal')}: $error',style:TextStyle(color:scheme.error))],const SizedBox(height:20),FilledButton(key:const Key('uninstallStart'),onPressed:remove,child:Text(clientRunning?t('Повторить','Retry'):t('Удалить','Uninstall'))),TextButton(onPressed:closeWindow,child:Text(t('Отмена','Cancel')))],
      ])))))]);
      return c.maxWidth>=630?Row(crossAxisAlignment:CrossAxisAlignment.stretch,children:[SizedBox(width:c.maxWidth*.34,child:hero),Expanded(child:content)]):Column(children:[SizedBox(height:90,width:double.infinity,child:hero),Expanded(child:content)]);
    })))));
  }
}
