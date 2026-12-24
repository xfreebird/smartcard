#!/usr/bin/env python3
"""Additional UI journeys: file-format popup and the empty embedded browser."""
import os,pathlib,subprocess,time,re,json,hashlib,xml.etree.ElementTree as ET,io
from PIL import Image
ROOT=pathlib.Path(__file__).resolve().parents[2];ADB=os.environ.get('GUIDE_ADB',str(pathlib.Path.home()/'Library/Android/sdk/platform-tools/adb'));S=os.environ.get('GUIDE_ANDROID_SERIAL','emulator-5562')
if not re.fullmatch(r'emulator-\d+',S):raise SystemExit('Choose an explicit Android emulator serial.')
XML=ROOT/'.local/guide-layouts/android';EVIDENCE=ROOT/'docs/user-guide/android-evidence.json'
APK=ROOT/'android/app/build/outputs/apk/debug/app-debug.apk'
APK_SHA=hashlib.sha256(APK.read_bytes()).hexdigest() if APK.is_file() else None
def run(*a):return subprocess.check_output([ADB,'-s',S,*map(str,a)],timeout=60,stderr=subprocess.STDOUT)
def sh(*a):return run('shell',*a)
def layout():
 sh('uiautomator','dump','--compressed','/sdcard/esb-guide.xml');return sh('cat','/sdcard/esb-guide.xml')
def tap(label,partial=False,screen=None):
 for attempt in range(3):
  xml=screen if screen and not attempt else layout()
  if b'package="md.esemnbun.app"' not in xml:continue
  for n in ET.fromstring(xml).iter('node'):
   if n.get('package') not in (None,'md.esemnbun.app'):continue
   v=n.get('text') or n.get('content-desc') or ''
   if v==label or (partial and label in v):
    b=list(map(int,re.findall(r'\d+',n.get('bounds',''))))
    if len(b)==4 and b[2]>b[0] and b[3]>b[1]:sh('input','tap',(b[0]+b[2])//2,(b[1]+b[3])//2);time.sleep(.4);return
  time.sleep(.5)
 raise RuntimeError('Cannot find '+label)
def save(platform,lang,name,mode):
 time.sleep(.4)
 xml=layout()
 if b'package="md.esemnbun.app"' not in xml:
  raise RuntimeError(f'Unexpected foreground window: {platform}/{lang}/{name}')
 if any(strings[key].encode() in xml for key in ('demo_mode_disclaimer','demo_mode_description')):
  raise RuntimeError('Demo wording in guide capture')
 (XML/f'{platform}-{lang}-{name}.xml').write_bytes(xml)
 data=run('exec-out','screencap','-p')
 image=Image.open(io.BytesIO(data))
 if image.size!=(w,h):
  raise RuntimeError(f'Unexpected size {image.size}')
 path=ROOT/f'website/static/img/guide/{platform}/{lang}/{name}.png'
 path.write_bytes(data)
 summary=json.loads(EVIDENCE.read_text())
 record={
  'file':str(path.relative_to(ROOT)),'platform':platform,'language':lang,'pixels':list(image.size),
  'theme':'light','synthetic':mode=='mock','dataSource':'fictional fixture','bannerHidden':True,
  'serial':S,'imageSha256':hashlib.sha256(data).hexdigest(),'capturedAt':time.time(),
  'scenario':'documents' if name=='format' else 'empty',
  'page':'sign' if name=='format' else 'browser',
  'dialog':'format-menu' if name=='format' else 'browser-window',
 }
 if APK_SHA:record['apkSha256']=APK_SHA
 summary['screenshots']=[r for r in summary['screenshots'] if r['file']!=record['file']]+[record]
 EVIDENCE.write_text(json.dumps(summary,ensure_ascii=False,indent=2)+'\n')
 print(platform,lang,name,flush=True)
 return xml
for platform,w,h,d in [('android-phone',1080,2400,420),('android-tablet',1600,1100,160)]:
 if os.environ.get('GUIDE_CAPTURE_PLATFORM',platform)!=platform:continue
 sh('am','force-stop','md.esemnbun.app');sh('wm','size',f'{w}x{h}');sh('wm','density',d);time.sleep(.8)
 # Reset Android's demo clock after a density switch or status icons can duplicate.
 sh('settings','put','system','time_12_24','24')
 sh('settings','put','global','sysui_demo_allowed','1')
 sh('am','broadcast','--user','0','-a','com.android.systemui.demo','--es','command','exit')
 sh('settings','put','global','sysui_tuner_demo_on','1')
 for command,options in [('enter',[]),('clock',['--es','hhmm','0941']),('notifications',['--es','visible','false']),
       ('network',['--es','mobile','hide','--es','wifi','hide'])]:
  sh('am','broadcast','--user','0','-a','com.android.systemui.demo','--es','command',command,*options)
 for lang in ['en','ro','ru']:
  if os.environ.get('GUIDE_CAPTURE_LANGUAGE',lang)!=lang:continue
  strings={n.get('name'):''.join(n.itertext()) for n in ET.parse(ROOT/f'android/app/src/main/res/{"values" if lang=="ro" else "values-"+lang}/strings.xml').getroot()}
  sh('am','force-stop','md.esemnbun.app');sh('cmd','locale','set-app-locales','md.esemnbun.app','--locales',lang)
  sh('am','start','-W','-n','md.esemnbun.app/md.moldsign.app.MainActivity','--es','demo','documents','--es','demo_page','sign','--ez','store_capture','true');time.sleep(1)
  tap(strings['file_options']);save(platform,lang,'format','mock')
  # The debug capture window supplies an empty fictional wallet and opens the real WebView chrome
  # without starting the foreground service. Captures exercise controls, not a live signing session.
  sh('am','force-stop','md.esemnbun.app')
  sh('am','start','-W','-n','md.esemnbun.app/md.moldsign.app.MainActivity','--es','demo','empty','--es','demo_page','browser','--es','capture_dialog','browser-window','--ez','store_capture','true')
  time.sleep(1);tap(strings['browser_bookmarks']);menu=save(platform,lang,'browser-menu','mock')
  tap(strings['browser_bookmark_manage'],screen=menu);bookmarks=save(platform,lang,'bookmarks','mock')
  tap(strings['browser_bookmark_add'],screen=bookmarks);save(platform,lang,'bookmark','mock')
  sh('input','keyevent','4');time.sleep(.3);sh('input','keyevent','4');time.sleep(.3)
  tap(strings['browser_bookmarks']);tap(strings['browser_clear_data']);save(platform,lang,'browser-data','mock')
sh('am','force-stop','md.esemnbun.app');sh('wm','size','reset');sh('wm','density','reset')
