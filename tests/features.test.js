'use strict';
const assert=require('node:assert/strict'),{parsePlayers,summarize}=require('../site/extras.js'),{buildRound,freshMatching}=require('../site/engine.js');
assert.deepEqual(parsePlayers('\ufeff名前,Twitter ID\r\n"A,B",@TEST_A\r\nC,test_c'),[{name:'A,B',twitterId:'test_a'},{name:'C',twitterId:'test_c'}]);
assert.equal(parsePlayers('A\ta\nB\tb').length,2);assert.throws(()=>parsePlayers('A,a\nB,@A'));assert.throws(()=>parsePlayers('A,a\n"B,b'));assert.throws(()=>parsePlayers(Array.from({length:33},(_,i)=>`N${i},id${i}`).join('\n')));
const data={entries:[{eventId:1,deck:'X'},{eventId:2,deck:'Y'},{eventId:3,deck:'X'}],matches:[{eventId:1,deck:'X',result:'win',first:true},{eventId:1,deck:'X',result:'draw',first:false},{eventId:2,deck:'Y',result:'lose',first:null},{eventId:3,deck:'X',result:'bye',first:null}]};const a=summarize(data);assert.equal(a.events,3);assert.equal(a.bye,1);assert.deepEqual(a.total,{w:1,l:1,d:1,n:3});assert.equal(a.decks[0].usage,2/3);assert.equal(a.first.w,1);assert.equal(a.second.d,1);assert.equal(a.unknown.l,1);
let seed=427;function rng(){seed=(Math.imul(seed,1664525)+1013904223)>>>0;return seed/4294967296;}
const s={players:Array.from({length:32},(_,i)=>({id:i+1,seed:i,dropped:false})),rounds:[]};let maxMs=0,repeat=0;for(let i=0;i<30;i++){const start=performance.now(),r=buildRound(s,rng);maxMs=Math.max(maxMs,performance.now()-start);assert.equal(new Set(r.matches.flatMap(m=>[m.a,m.b])).size,32);for(const m of r.matches){m.result=['a','b','draw'][Math.floor(rng()*3)];m.sideA=6;m.sideB=3;repeat+=+m.repeat;}s.rounds.push(r);}console.log('CSV/analysis assertions PASS; 32 players / 30 rounds, max '+maxMs.toFixed(2)+'ms, repeat tables '+repeat+' (where necessary for that round pool)');
// compare matching cardinality to exact brute force on random small general graphs
for(let k=0;k<300;k++){const n=12,prob=rng(),c=Array.from({length:n},()=>Array(n));for(let i=0;i<n;i++)for(let j=i+1;j<n;j++)c[i][j]=[rng()<prob?0:1,0,0,0,0,0];const got=freshMatching(c,n).filter(x=>x!==-1).length/2;let memo=new Map();function brute(mask){if(!mask)return 0;if(memo.has(mask))return memo.get(mask);const b=mask&-mask,i=31-Math.clz32(b),rest=mask^b;let best=brute(rest);for(let bits=rest;bits;bits&=bits-1){const bb=bits&-bits,j=31-Math.clz32(bb);if(c[i][j][0]===0)best=Math.max(best,1+brute(rest^bb));}memo.set(mask,best);return best;}assert.equal(got,brute((1<<n)-1));}console.log('Fresh-pair blossom cardinality vs exhaustive oracle: 300 graphs PASS');
const {eventDeckStats}=require('../site/extras.js');
const oneEvent={players:[{id:1,deck:'X'},{id:2,deck:' X '},{id:3,deck:'Y'},{id:4,deck:''},{id:5,deck:'Y',dropped:true}],rounds:[{matches:[{a:1,b:2,result:'a'},{a:3,b:4,result:'draw'},{a:5,b:null,result:'bye'}]},{matches:[{a:1,b:3,result:'b'},{a:2,b:4,result:null}]}]};
const es=eventDeckStats(oneEvent),x=es.decks.find(x=>x.name==='X'),y=es.decks.find(x=>x.name==='Y');assert.equal(x.entries,2);assert.equal(x.usage,.4);assert.equal(x.w,1);assert.equal(x.l,2);assert.equal(x.n,3);assert.equal(y.usage,.4);assert.equal(y.w,1);assert.equal(y.d,1);assert.equal(es.total.n,6);assert.equal(es.decks.find(x=>x.name==='未登録').usage,.2);assert.equal(eventDeckStats({players:[],rounds:[]}).total.n,0);console.log('V3.3 tournament-specific deck aggregation: PASS');

const {deckBreakdown}=require('../site/extras.js');
const breakdown=deckBreakdown({entries:[{eventId:1,deck:'Y'}],matches:[{eventId:1,deck:' X ',result:'win',first:true},{eventId:1,deck:'X',result:'draw',first:false},{eventId:1,deck:'Y',result:'lose',first:null},{eventId:1,deck:'Y',result:'bye',first:null}]});
assert.equal(breakdown.decks[0].usage,2/3);assert.equal(breakdown.decks[0].first.w,1);assert.equal(breakdown.decks[0].second.d,1);assert.equal(breakdown.decks[1].unknown.l,1);assert.equal(breakdown.total.n,3);
const changedDeck={settings:{mode:'casual'},players:[{id:1,deck:'Y'},{id:2,deck:'Z'}],rounds:[{matches:[{a:1,b:2,result:'a',first:'a',deckA:'X',deckB:'Z'}]},{matches:[{a:1,b:2,result:'b',first:'b',deckA:'Y',deckB:'Z'}]}]};
const changedStats=eventDeckStats(changedDeck);assert.equal(changedStats.decks.find(x=>x.name==='X').w,1);assert.equal(changedStats.decks.find(x=>x.name==='Y').l,1);assert.equal(changedStats.decks.find(x=>x.name==='X').usage,.25);assert.equal(changedStats.decks.find(x=>x.name==='Z').usage,.5);
for(const n of [4,5,12,13,20,21,31,32]){const s={settings:{mode:'casual'},players:Array.from({length:n},(_,i)=>({id:i+1,seed:i,dropped:false})),rounds:[]};for(let r=0;r<Math.min(n,6);r++){let local=1234+r;const random=()=>{local=(Math.imul(local,1664525)+1013904223)>>>0;return local/4294967296;};const a=buildRound(s,random);assert.equal(new Set(a.matches.flatMap(m=>[m.a,m.b].filter(x=>x!=null))).size,n);if(r===1&&n>=4)assert.equal(a.matches.filter(m=>m.repeat).length,0);const alt=JSON.parse(JSON.stringify(s));for(const round of alt.rounds)for(const m of round.matches)if(m.b)m.result=m.result==='a'?'b':'a';local=1234+r;assert.deepEqual(buildRound(alt,random),a);for(const m of a.matches)if(m.b)m.result='a';s.rounds.push(a);}if(n%2)assert.equal(new Set(s.rounds.flatMap(r=>r.matches.filter(m=>m.b==null).map(m=>m.a))).size,s.rounds.length);}
console.log('V3.4: deck snapshots and turn breakdown; score-independent random pairing at 4–32 players, no second-round repeats, fair bye: PASS');

const {validRecipeCode,recipeURL,advancedStats}=require('../site/extras.js');
const recipe='AbCd12-EfGh34-IjKl56';
assert.equal(recipeURL(recipe),'https://www.pokemon-card.com/deck/deck.html?deckID='+recipe);
assert.equal(recipeURL(' '+recipe+' '),recipeURL(recipe));assert.equal(recipeURL('javascript:alert(1)'),null);assert.equal(recipeURL(recipe+'?x=1'),null);assert.equal(validRecipeCode(''),false);assert.equal(validRecipeCode('ＡbCd12-EfGh34-IjKl56'),false);
const advData={matches:[{deck:'X',deckCode:recipe,opponentDeck:'Y',result:'win'},{deck:'X',deckCode:'New123-New456-New789',opponentDeck:'Y',result:'lose'},{deck:'X',opponentDeck:'Z',result:'draw'},{deck:'X',deckCode:recipe,opponentDeck:'Y',result:'bye'},{deck:'Y',deckCode:recipe,opponentDeck:'Z',result:'win'}]};
const adv=advancedStats(advData,new Set(['X']));assert.equal(adv.codes.length,3);assert.equal(adv.codes.find(x=>x.code===recipe).w,1);assert.equal(adv.codes.find(x=>x.code==='').d,1);assert.equal(adv.opponents.find(x=>x.opp==='Y').n,2);assert.equal(adv.opponents.find(x=>x.opp==='Y').w,1);assert.equal(advancedStats(advData,new Set()).codes.length,0);
console.log('V3.5 recipe URL safety, construction and matchup aggregation: PASS');

const {stats:lateStats}=require('../site/engine.js');
for(const mode of ['swiss','casual']){
 const state={settings:{mode},players:[{id:1,seed:1},{id:2,seed:2},{id:3,seed:3,joinRound:2}],rounds:[{number:1,matches:[{a:1,b:2,result:'a'}]}]};
 const repair=buildRound({...state,rounds:[]});assert.equal(repair.matches.length,1);assert.equal(repair.matches.flatMap(m=>[m.a,m.b]).includes(3),false);
 const next=buildRound(state);assert.equal(new Set(next.matches.flatMap(m=>[m.a,m.b].filter(x=>x!=null))).size,3);
 const p=lateStats(state).get(3);assert.equal(p.points,0);assert.equal(p.played,0);assert.equal(p.bye,0);assert.equal(p.l,0);
 state.players[2].dropped=true;assert.equal(buildRound(state).matches.flatMap(m=>[m.a,m.b]).includes(3),false);
}
console.log('V3.7 late entry excludes current-round repair; next pairing and zero missed-round stats: PASS');
