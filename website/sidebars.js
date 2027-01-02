import navigation from './src/data/guide-navigation.json' with {type:'json'};

const taskCategory = (id,label) => {
  const platform=navigation.platforms.find(item=>item.id===id);
  return {type:'category',label,link:{type:'doc',id:`platforms/${id}`},collapsed:true,
    items:platform.topics.map(topic=>`platforms/${id}/${topic.id}`)};
};
export default {
  developers: [
    'developers/overview',
    {type:'category',label:'Build it by hand',collapsed:false,items:[
      'developers/build-by-hand/what-we-build',
      'developers/build-by-hand/talk-to-a-card',
      'developers/build-by-hand/protected-session',
      'developers/build-by-hand/certificate-pin-signature',
      'developers/build-by-hand/signed-pdf',
      'developers/build-by-hand/xml-and-checking',
      'developers/build-by-hand/websites',
      'developers/build-by-hand/tokens-nfc-phones',
      'developers/build-by-hand/apps-scripts-agents',
      'developers/build-by-hand/prove-it',
      'developers/build-by-hand/ship-it',
      'developers/build-by-hand/maintain-it',
    ]},
    {type:'category',label:'How it works',collapsed:false,items:[
      'developers/architecture',
      'developers/card-protocol',
      'developers/reader-protocol',
      'developers/formats-and-bridge',
      'developers/networking',
      'developers/design-system',
    ]},
    {type:'category',label:'Build and deliver',collapsed:false,items:[
      'developers/build-and-run',
      'developers/testing',
      'developers/release-pipeline',
      'developers/releasing',
      'developers/website',
    ]},
    'developers/agents',
    'developers/glossary',
    {type:'link',label:'User guides',href:'/docs/platforms/'},
  ],
  guide: [
    'start',
    {type:'link',label:'Developer documentation (English)',href:'/docs/developers/overview/'},
    'mcp-moldsign',
    'integrations/mcp-agents',
    {type:'category',label:'Platform guides',link:{type:'doc',id:'platforms'},items:[
      {...taskCategory('macos','Mac'),items:[...taskCategory('macos','Mac').items,taskCategory('macos-cli','Command line (CLI) — Mac')]},
      taskCategory('ios','iPhone'),
      taskCategory('ipad','iPad'),
      {type:'category',label:'Android',collapsed:true,items:[taskCategory('android','Android phone'),taskCategory('android-tablet','Android tablet')]},
      {...taskCategory('linux','Linux'),items:[...taskCategory('linux','Linux').items,taskCategory('linux-cli','Command line (CLI) — Linux')]},
      {...taskCategory('windows','Windows'),items:[...taskCategory('windows','Windows').items,taskCategory('windows7','Windows 7, 8 and 8.1'),taskCategory('windows-cli','Command line (CLI) — Windows')]},
    ]},
    {type:'category',label:'Concepts and shared guidance',collapsed:true,items:['moldsign','signing','nfc','browser','troubleshooting']},
  ],
};
