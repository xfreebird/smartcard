import assert from 'node:assert/strict';
import {readFileSync,existsSync} from 'node:fs';
import {test} from 'node:test';
import GithubSlugger from 'github-slugger';
const site=new URL('../',import.meta.url);
const nav=JSON.parse(readFileSync(new URL('src/data/guide-navigation.json',site)));
const previous=JSON.parse(readFileSync(new URL('../docs/user-guide/content/legacy-anchors.json',site)));
const read=(locale,file)=>readFileSync(new URL(`${locale==='en'?'docs':`i18n/${locale}/docusaurus-plugin-content-docs/current`}/platforms/${file}.md`,site),'utf8');
test('task directories preserve panels, device navigation and old localized bookmarks',()=>{
 let pages=0,panels=0,anchors=0;
 for(const locale of ['en','ro','ru']) for(const platform of nav.platforms){
  const overview=read(locale,platform.id);
  assert.match(overview,/^description: ".{60,}"$/m);
  assert.ok(platform.topics.some(topic=>topic.id==='signing'));
  if(platform.kind==='app') assert.ok(platform.topics.some(topic=>topic.id==='saved-cards'));
  assert.match(overview,/<GuideDirectory platform=/);
  assert.doesNotMatch(overview,/<GuideScreenshot /);
  const destinations=new Map();
  for(const topic of platform.topics){
   const text=read(locale,`${platform.id}/${topic.id}`);
   if(platform.kind==='cli'){
    assert.doesNotMatch(text,/esemnbun(?:-mcp|\s+mcp\b)/);
    if(topic.id==='signing') assert.match(text,/esemnbun sign .*--stamp-at-page/);
    if(topic.id==='verification') assert.match(text,/esemnbun verify --json/);
   }
   const count=(text.match(/<GuideScreenshot /g)||[]).length;
   if(platform.id==='windows-cli'){
    assert.ok(count>0,`Windows task must have numbered illustrations: ${locale}/${platform.id}/${topic.id}`);
    assert.doesNotMatch(text,/<PlatformScreenshots/);
   }
   assert.equal(count,topic.panels[locale]);
   assert.equal(count,topic.panels.en,`Different illustration count: ${locale}/${platform.id}/${topic.id}`);
   panels+=count;pages++;
   const folder=locale==='en'?'docs':`i18n/${locale}/docusaurus-plugin-content-docs/current`;
   const taskUrl=new URL(`${folder}/platforms/${platform.id}/${topic.id}.md`,site);
   for(const [,link] of text.matchAll(/\]\((\.{1,2}\/[^)#?]+\.md)(?:#[^)]*)?\)/g))
    assert.ok(existsSync(new URL(link,taskUrl)),`${locale}/${platform.id}/${topic.id}: missing ${link}`);
   for(const [,target] of text.matchAll(/pagination_(?:prev|next): "([^"]+)"/g)) assert.ok(target===`platforms/${platform.id}`||target.startsWith(`platforms/${platform.id}/`));
   const slugger=new GithubSlugger();
   destinations.set(topic.id,new Set([...text.matchAll(/^#{1,6} (.+)$/gm)].map(([,heading])=>slugger.slug(heading))));
  }
  for(const target of Object.values(platform.anchors[locale])){
   const [topic,anchor]=target.split(/\/#?/);assert.ok(anchor?destinations.get(topic)?.has(anchor):destinations.has(topic),`${locale}/${platform.id}/${target}`);anchors++;
  }
  for(const [bookmark,topic] of Object.entries(previous[platform.id]?.[locale]??{})){
   assert.equal(platform.anchors[locale][bookmark]?.split('/')[0],topic);
  }
 }
 assert.deepEqual({pages,panels,anchors},{pages:429,panels:828,anchors:675});
});

test('addresses of earlier task pages forward to the current page', () => {
 for (const locale of ['en', 'ro', 'ru']) for (const platform of ['macos', 'ios', 'ipad', 'android', 'android-tablet', 'linux', 'windows']) {
  for (const [old, now] of [['encrypt-password', 'protect'], ['decrypt-file', 'protect'], ...(platform === 'windows' ? [] : [['results', 'verification']])]) {
   const text = read(locale, `${platform}/${old}`);
   assert.match(text, /^unlisted: true$/m);
   assert.ok(text.includes(`to="/docs/platforms/${platform}/${now}/"`), `${locale}/${platform}/${old}`);
  }
 }
});

test('app guides speak about the task, not about releases', () => {
 for (const platform of nav.platforms.filter(item => item.kind === 'app')) for (const locale of ['en', 'ro', 'ru'])
  for (const topic of platform.topics)
   assert.doesNotMatch(read(locale, `${platform.id}/${topic.id}`), /release-gated|candidate app|0\.2\.\d+|\{[^}]*\|/i);
});
