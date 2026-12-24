#!/usr/bin/env python3
"""Capture isolated, localized Android guide fixtures on an explicit emulator."""
import hashlib,json,pathlib,subprocess,time,io,re,os
from PIL import Image
import xml.etree.ElementTree as ET
ROOT=pathlib.Path(__file__).resolve().parents[2]
ADB=os.environ.get('GUIDE_ADB',str(pathlib.Path.home()/'Library/Android/sdk/platform-tools/adb'))
SERIAL=os.environ.get('GUIDE_ANDROID_SERIAL','emulator-5562')
if not re.fullmatch(r'emulator-\d+', SERIAL): raise SystemExit('Choose an explicit Android emulator serial.')
APK=ROOT/'android/app/build/outputs/apk/debug/app-debug.apk'
OUT=ROOT/'website/static/img/guide'; XML=ROOT/'.local/guide-layouts/android'; XML.mkdir(parents=True, exist_ok=True, mode=0o700)
STATES=[('connect','permission','sign',None,None,False),('sign','batch','sign',None,None,False),('format','documents','sign','format-menu',None,False),('stamp','documents','sign',None,None,True),('pin','pin','sign',None,None,False),('results','results','sign',None,None,False),('verify','verify-valid','verify',None,None,False),('certificate','verify-valid','verify',None,'certificate',False),('original','verify-xml-missing','verify',None,None,False),('documents','cards','activity',None,None,False),('details','cards','activity','document-details',None,False),('history','history-review','activity','history',None,False),('browser','cards','browser',None,None,False),('card','cards','settings','saved-cards',None,False),('about','cards','settings','about',None,False)]
STATES += [('sign-failure','sign-failure','sign',None,None,False),('sign-progress','documents','sign',None,None,False),('verify-invalid','verify-invalid','verify',None,None,False),('verify-unconfirmed','verify-unconfirmed','verify',None,None,False),('verify-none','verify-none','verify',None,None,False)]
STATES += [('settings','cards','settings','settings',None,False)]
STATES += [
    ('nfc-sign','noreader','sign',None,None,False),
    ('reader-sign','one','sign',None,None,False),
    ('saved-cards','cards','settings','saved-cards',None,False),
    ('identity','cards','settings','saved-cards',None,False),
    ('browser-authentication','one','browser','browser-authentication',None,False),
    ('cards-current','cards','settings','settings',None,False),
    ('protect-menu-light','cards','activity','protect-menu',None,False),
    ('verify-technical','verify-valid','verify',None,'technical',False),
    ('verify-current','verify-review','verify',None,None,False),
    ('protect-password-light','cards','activity','protect-encrypt',None,False),
    ('protect-certificate-light','cards','activity','protect-certificate',None,False),
    ('protect-decrypt-light','cards','activity','protect-decrypt',None,False),
    ('protect-rsa-decrypt-light','cards','activity','protect-certificate-decrypt',None,False),
    ('protect-complete-light','cards','activity','protect-encrypt-complete',None,False),
    ('protect-decrypt-complete-light','cards','activity','protect-decrypt-complete',None,False),
]
if os.environ.get('GUIDE_CAPTURE_STATES'):
    selected=set(os.environ['GUIDE_CAPTURE_STATES'].split(',')); STATES=[state for state in STATES if state[0] in selected]
def run(*args,timeout=60):
    if args==('exec-out','screencap','-p') and os.environ.get('GUIDE_DISPLAY_ID'):args=(*args,'-d',os.environ['GUIDE_DISPLAY_ID'])
    return subprocess.check_output([ADB,'-s',SERIAL,*map(str,args)],stderr=subprocess.STDOUT,timeout=timeout)
def sh(*args):return run('shell',*args)
def layout():
    sh('uiautomator','dump','--compressed','/sdcard/esb-guide.xml')
    return sh('cat','/sdcard/esb-guide.xml')
def tap(label):
    for _ in range(3):
        for node in ET.fromstring(layout()).iter('node'):
            if node.get('package')!='md.esemnbun.app' or label not in (node.get('text'),node.get('content-desc')):continue
            x1,y1,x2,y2=map(int,re.findall(r'-?\d+',node.get('bounds')))
            if x2>x1 and y2>y1:
                sh('input','tap',(x1+x2)//2,(y1+y2)//2);time.sleep(.5)
                return
    raise RuntimeError('Cannot find '+label)
def swipe_up():
    sh('input','swipe',int(w*.55),int(h*.78),int(w*.55),int(h*.24),'250'); time.sleep(.35)
def label(key):
    values='values' if lang=='ro' else 'values-'+lang
    root=ET.parse(ROOT/f'android/app/src/main/res/{values}/strings.xml')
    return root.find(f"string[@name='{key}']").text
run('wait-for-device',timeout=120)
for _ in range(120):
    if sh('getprop','sys.boot_completed').strip()==b'1':break
    time.sleep(1)
else:raise RuntimeError('Android emulator boot did not complete')
run('install','-r',APK,timeout=120)
sh('wm','dismiss-keyguard')
sh('am','force-stop','md.esemnbun.app')
sh('run-as','md.esemnbun.app','mkdir','-p','cache/qa-capture','shared_prefs')
run('push',ROOT/'android/core/build/pades-test/sample-signed.pdf','/data/local/tmp/esb-guide-signed.pdf')
sh('run-as','md.esemnbun.app','cp','/data/local/tmp/esb-guide-signed.pdf','cache/qa-capture/signed.pdf')
notice=XML/'notice.xml';notice.write_text('<?xml version="1.0" encoding="utf-8"?><map><boolean name="independence_notice_v1" value="true" /></map>')
run('push',notice,'/data/local/tmp/esb-guide-notice.xml');sh('run-as','md.esemnbun.app','cp','/data/local/tmp/esb-guide-notice.xml','shared_prefs/public_information.xml')
# Let AppCompat complete its one-time stored-language migration before choosing
# the first capture locale; migration can otherwise overwrite that first choice.
sh('am','start','-W','-n','md.esemnbun.app/md.moldsign.app.MainActivity','--es','demo','cards','--ez','store_capture','true')
time.sleep(2)
sh('am','force-stop','md.esemnbun.app')
sh('settings','put','system','accelerometer_rotation','0');sh('wm','user-rotation','lock','0');sh('cmd','uimode','night','no')
for key in ['window_animation_scale','transition_animation_scale','animator_duration_scale']:sh('settings','put','global',key,'0')
apk_sha=hashlib.sha256(APK.read_bytes()).hexdigest()
source_commit=subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip()
source_dirty=bool(subprocess.check_output(['git','status','--porcelain','--','android'],cwd=ROOT,text=True).strip())
records=[]
evidence=ROOT/'docs/user-guide/android-evidence.json'
if evidence.exists(): records=json.loads(evidence.read_text()).get('screenshots',[])
for platform,w,h,density in [('android-phone',1080,2400,420),('android-tablet',1600,1100,160)]:
    if os.environ.get('GUIDE_CAPTURE_PLATFORM',platform)!=platform:continue
    sh('am','force-stop','md.esemnbun.app');sh('wm','size',f'{w}x{h}');sh('wm','density',density);time.sleep(1)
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
        sh('am','force-stop','md.esemnbun.app');sh('cmd','locale','set-app-locales','md.esemnbun.app','--locales',lang)
        folder=OUT/platform/lang;folder.mkdir(parents=True,exist_ok=True)
        for name,scenario,page,dialog,expand,stamp in STATES:
            path=folder/(name+'.png');xmlpath=XML/f'{platform}-{lang}-{name}.xml'
            if path.exists() and xmlpath.exists() and os.environ.get('GUIDE_CAPTURE_REFRESH') != '1':continue
            if os.environ.get('GUIDE_CAPTURE_RESUME') and path.exists() and xmlpath.exists():
                digest=hashlib.sha256(path.read_bytes()).hexdigest()
                if b'package="md.esemnbun.app"' in xmlpath.read_bytes() and any(
                    r.get('apkSha256')==apk_sha and r.get('imageSha256')==digest and r['file']==str(path.relative_to(ROOT)) for r in records
                ): continue
            # MainActivity resets navigation and dialog state for each Debug screenshot intent.
            run('logcat','-c')
            args=['am','start','-W','--activity-single-top','-n','md.esemnbun.app/md.moldsign.app.MainActivity','--es','demo',scenario,'--es','demo_page',page,'--ez','store_capture','true']
            method='nfc' if name in ('nfc-sign','browser-authentication','cards-current') else 'reader'
            args+=['--es','capture_method',method]
            if dialog:args+=['--es','capture_dialog',dialog]
            if expand:args+=['--es','capture_expand',expand]
            if stamp:args+=['--ez','stamp_preview','true']
            if name=='sign-progress':args+=['--es','capture_step','Signing']
            sh(*args)
            expected='capture-ready:activity' if dialog=='document-details' else 'capture-scroll-ready:'+page if name in ['sign-failure','sign-progress','verify-invalid','verify-unconfirmed','verify-none'] else 'ready:'+page
            for _ in range(100):
                if expected in run('logcat','-d','-s','MoldSignDemo:I').decode(errors='replace'):break
                time.sleep(.15)
            else:raise RuntimeError(f'Not ready: {platform}/{lang}/{name}')
            time.sleep(.45)
            if name=='format':tap(label('file_options'))
            if name=='browser-authentication':tap(label('browser_nfc_method'))
            if name in ('identity','card'):tap('ION POPESCU')
            if name=='card':
                swipe_up()
                tap(label('eidui_certificate_heading'))
                swipe_up()
                swipe_up()
            if name=='settings':
                for _ in range(3):swipe_up()
            if name=='pin':sh('input','keyevent','4');time.sleep(.25)
            # Certificate details are below the result summary on compact screens.
            if name in ('certificate','verify-technical'):
                for _ in range(2):sh('input','swipe',int(w*.6),int(h*.78),int(w*.6),int(h*.3),'250');time.sleep(.2)
            if name=='browser':
                sh('input','swipe',int(w*.7),int(h*.75),int(w*.7),int(h*.25),'250');time.sleep(.3)
            xml=layout()
            if name in ('protect-complete-light','protect-decrypt-complete-light'):
                # The fixture completes asynchronously after the activity is ready.
                for _ in range(4):
                    if label('protect_saved').encode() in xml:break
                    time.sleep(.3)
                    xml=layout()
                else:raise RuntimeError(f'Protection result missing: {platform}/{lang}/{name}')
            if name in ('identity','card') and b'EA000001' not in xml and b'1A4C9E21' not in xml:
                raise RuntimeError(f'Fictional identity missing: {platform}/{lang}/{name}')
            if name=='saved-cards' and (b'ION POPESCU' not in xml or b'ANA RUSU' not in xml):
                raise RuntimeError(f'Expected two fictional cards: {platform}/{lang}/{name}')
            if name=='format' and label('file_signing_type').encode() not in xml:
                raise RuntimeError(f'File options missing: {platform}/{lang}/{name}')
            if name=='browser-authentication' and label('browser_authentication_method').encode() not in xml:
                raise RuntimeError(f'Browser authentication sheet missing: {platform}/{lang}/{name}')
            if b'package="md.esemnbun.app"' not in xml: raise RuntimeError(f'Unexpected foreground window: {platform}/{lang}/{name}')
            if name=='results' and b'DEMO-Application-NOT-SIGNED.pdf' not in xml:
                raise RuntimeError(f'Completed sample files missing: {platform}/{lang}/{name}')
            xmlpath.write_bytes(xml)
            if any(label(key).encode() in xml for key in ('demo_mode_disclaimer','demo_mode_description')):
                raise RuntimeError('Demo wording in guide capture')
            data=run('exec-out','screencap','-p');im=Image.open(io.BytesIO(data));im.load()
            if im.size!=(w,h):raise RuntimeError(f'Unexpected size {im.size}')
            path.write_bytes(data)
            rec={'staticSigningStep':'Signing' if name=='sign-progress' else None,'file':str(path.relative_to(ROOT)),'platform':platform,'language':lang,'pixels':list(im.size),'scenario':scenario,'method':method,'page':page,'dialog':dialog,'expanded':expand,'theme':'light','synthetic':True,'bannerHidden':True,'serial':SERIAL,'apkSha256':apk_sha,'imageSha256':hashlib.sha256(data).hexdigest(),'capturedAt':time.time()}
            if os.environ.get('GUIDE_CAPTURE_HOST'):rec['captureHost']=os.environ['GUIDE_CAPTURE_HOST']
            rec['sourceCommit']=source_commit
            rec['sourceHasLocalChanges']=source_dirty
            records=[r for r in records if r['file']!=rec['file']]+[rec]
            evidence.parent.mkdir(exist_ok=True,parents=True)
            summary=json.loads(evidence.read_text()) if evidence.exists() else {'commit':subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip(),'build':'current source Debug APK','hardwareUsed':False,'realPinEntered':False,'validationLimits':['Mock presentation captures do not prove USB or physical card signing.','About may report Debug marketing version; use release availability from Downloads.','Certificate verification fixture details include deliberate example wording.']}
            summary['screenshots']=records
            evidence.write_text(json.dumps(summary,ensure_ascii=False,indent=2)+'\n')
            print(platform,lang,name,flush=True)
sh('am','force-stop','md.esemnbun.app');sh('wm','size','reset');sh('wm','density','reset')
