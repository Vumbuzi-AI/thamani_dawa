from pathlib import Path
import re,shutil,urllib.request,html,hashlib,concurrent.futures,sys
r=Path(__file__).resolve().parents[1]; src=Path(sys.argv[1] if len(sys.argv)>1 else r.parent/'thamani-landing')/'dist/client'; dst=r/'priv/static/landing/canonical'
shutil.copytree(src,dst,dirs_exist_ok=True)
s=urllib.request.urlopen('http://localhost:4322/').read().decode()
urls=set(html.unescape(x) for x in re.findall(r'/_image\?[^\s"<>]+',s))
def image(url):
 name='rendered/'+hashlib.sha256(url.encode()).hexdigest()[:20]+'.webp'; p=dst/name;p.parent.mkdir(exist_ok=True)
 p.write_bytes(urllib.request.urlopen('http://localhost:4322'+url).read())
 return url,'/landing/canonical/'+name
for url,path in concurrent.futures.ThreadPoolExecutor(8).map(image,urls):
 s=s.replace(html.escape(url,quote=True),path).replace(url,path)
# Static assets are isolated from portal assets; navigation stays local.
roots=[p.name for p in src.iterdir()]
pattern=r'(?<=[`"\'(=])/(?:'+ '|'.join(re.escape(x) for x in roots)+r')(?=[/`"\')?])'
def remap(t):return re.sub(pattern,lambda m:'/landing/canonical'+m.group(),t)
s=remap(s)
s=re.sub(r'https://docs\.[^/"<>\s]+/?','/docs',s)
s=s.replace('https://app.td.uzskicorp.agency/login','/login').replace('https://app.td.uzskicorp.agency/signup','/signup')
s=s.replace('http://localhost:4322','__LANDING_ORIGIN__')
# Docs navigation stays in the same tab.
s=re.sub(r'(<a[^>]*href="/docs"[^>]*?)\s+target="_blank"',r'\1',s)
for p in dst.rglob('*'):
 if p.suffix in ['.js','.css','.svg','.webmanifest']:
  try:p.write_text(remap(p.read_text(encoding='utf8')),encoding='utf8')
  except UnicodeDecodeError:pass
sys.path.insert(0,str(r/'scripts'));from landing_header_patch import patch
s=patch(s)
(r/'priv/static/landing/home.html').write_text(s,encoding='utf8')
print('Exported canonical landing with',len(urls),'rendered images')
