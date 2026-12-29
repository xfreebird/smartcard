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
   if(platform.id==='windows'||platform.id==='windows-cli'){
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
   const [topic,anchor]=target.split('/#');assert.ok(destinations.get(topic)?.has(anchor),`${locale}/${platform.id}/${target}`);anchors++;
  }
  for(const [bookmark,topic] of Object.entries(previous[platform.id]?.[locale]??{})){
   assert.equal(platform.anchors[locale][bookmark]?.split('/#')[0],topic);
  }
 }
 assert.equal(pages,351);assert.equal(panels,861);assert.equal(anchors,675);
});

test('guides use the current localized card, stamp and settings labels', () => {
 const catalog = JSON.parse(readFileSync(new URL('../localization/catalog.json', site)));
 for (const app of nav.platforms.filter(platform => platform.kind === 'app')) {
  const source = {macos:'apple', ios:'apple', ipad:'apple', 'android-tablet':'android'}[app.id] ?? app.id;
  const labels = new Map(catalog.entries.filter(item => item.platform === source)
   .map(item => [item.key, item.translations]));
  for (const locale of ['en', 'ro', 'ru']) {
   const check = (topic, key) => {
    const name = labels.get(key)?.[locale];
    const page = `${app.id}/${topic}`;
    assert.ok(name && read(locale, page).includes(name), `${locale}/${page} needs ${key} (${name})`);
   };
   check('signing', source === 'windows' ? 'Stamp_SamePlace' : 'stamp_same_place');
   check('preferences', source === 'windows' ? 'Diag_Log' : 'diag_log');
   check('preferences', app.id === 'macos' ? 'settings_cards_tokens' : 'settings_card_reader');
   if (app.id === 'macos') {
    check('preferences', 'settings_connected');
    check('preferences', 'settings_saved_ids');
    check('saved-cards', 'settings_add_id');
   }
   check('preferences', source === 'windows' ? 'Token_NativeTitle' : 'token_native_title');
   check('preferences', source === 'linux' ? 'linux_demo_mode' : 'demo_mode_title');
   if (['macos', 'windows', 'linux'].includes(app.id)) {
    check(app.id === 'macos' ? 'automation' : 'approval', 'automation_title');
   } else {
    check('saved-cards', source === 'android' ? 'eidui_make_default' : 'signing_make_default');
    check('signing', 'computer_preview_share');
   }
  }
 }
});
