"""Fetch licensed, verified-source photos, optimize, and switch the UI to local assets.
This script is run by the asset import workflow, not at application runtime.
"""
import hashlib, io, json, pathlib, re, time
from urllib.parse import quote
import requests
from PIL import Image, ImageOps
ROOT=pathlib.Path(__file__).resolve().parent
static=ROOT/'static'
sources=json.loads((ROOT/'photo_sources.json').read_text())
session=requests.Session()
session.headers['User-Agent']='VedoraPhotoImporter/1.0 (https://github.com/AMANMISHRA1511/vendora; Wikimedia licensed asset import)'
Image.MAX_IMAGE_PIXELS=60_000_000
output=static/'photos'
output.mkdir(exist_ok=True)
for item in sources:
    name=item['file']
    digest=hashlib.md5(name.encode('utf-8')).hexdigest()
    encoded=quote(name,safe='()_,')
    path=f'{digest[0]}/{digest[:2]}/{encoded}'
    candidates=[f'https://upload.wikimedia.org/wikipedia/commons/thumb/{path}/960px-{encoded}',f'https://upload.wikimedia.org/wikipedia/commons/{path}']
    photo=None
    for url in candidates:
        for attempt in range(2):
            try:
                with session.get(url,timeout=(8,30),stream=True) as response:
                    response.raise_for_status()
                    if not response.headers.get('Content-Type','').startswith('image/'):
                        raise ValueError('Not an image response')
                    data=bytearray()
                    for chunk in response.iter_content(65536):
                        data.extend(chunk)
                        if len(data)>20_000_000:raise ValueError('Image exceeds 20 MB')
                with Image.open(io.BytesIO(data)) as im:
                    im.load()
                    if im.format not in ('JPEG','PNG','WEBP') or min(im.size)<180:raise ValueError('Unexpected photo format or size')
                    photo=ImageOps.exif_transpose(im).convert('RGB')
                break
            except (requests.RequestException,OSError,ValueError) as exc:
                print(item['key'],type(exc).__name__,str(exc)[:200],flush=True)
                time.sleep(2)
        if photo is not None:break
    if photo is None:raise RuntimeError('Unable to retrieve verified photograph '+name)
    photo.thumbnail((1280,960),Image.Resampling.LANCZOS)
    target=output/(item['key']+'.jpg')
    photo.save(target,'JPEG',quality=84,optimize=True,progressive=True)
    with Image.open(target) as im:im.verify()
    print(target.name,target.stat().st_size,'bytes',photo.size,flush=True)
    time.sleep(1)
# Only switch the UI once all five actual images exist and verify.
js=static/'app.js'
code=js.read_text()
mapping='const PHOTOS='+json.dumps({x['key']:'/static/photos/'+x['key']+'.jpg' for x in sources},ensure_ascii=False)+';'
code,count=re.subn(r'const PHOTOS=\{.*?\};',lambda _:mapping,code,count=1,flags=re.S)
if count!=1:raise RuntimeError('Photo map not found')
start=code.index('function credits()')
end=code.index('function pCard',start)
credits='<footer class="site-footer"><div><strong>'+ "'+e(ownerName())+'" +'</strong><p>Vedic puja &amp; personal appointments</p><p><a href="#book">Book an appointment</a> · <a href="#shop">Puja boxes</a> · <a href="#chat">Contact</a></p></div><details><summary>Photography credits</summary><p>Licensed representative ritual photographs, resized and cropped for display; not photographs of the actual products sold.</p>'
for item in sources:
    url='https://commons.wikimedia.org/wiki/File:'+quote(item['file'])
    license='https://creativecommons.org/licenses/by-sa/'+item['license']+'/'
    credits+='<p><a href="'+url+'" target="_blank" rel="noopener">'+item['file'].replace('_',' ')+'</a> — '+item['author']+', <a href="'+license+'" target="_blank" rel="noopener">CC BY-SA '+item['license']+'</a>.</p>'
credits+='</details></footer>'
# JSON-encode static parts; owner name is still HTML-escaped at runtime.
prefix,suffix=credits.split("'+e(ownerName())+'",1)
code=code[:start]+'function credits(){return '+json.dumps(prefix,ensure_ascii=False)+'+e(ownerName())+'+json.dumps(suffix,ensure_ascii=False)+';}\n'+code[end:]
js.write_text(code)
# Keep attribution with distributed files.
(output/'CREDITS.txt').write_text('\n'.join(x['key']+'.jpg: '+x['file']+' by '+x['author']+'; CC BY-SA '+x['license']+'; https://commons.wikimedia.org/wiki/File:'+quote(x['file'])+'; resized and re-encoded for web use.' for x in sources)+'\n')
