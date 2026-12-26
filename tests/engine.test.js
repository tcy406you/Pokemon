'use strict';
const assert=require('node:assert/strict'),{stats,rank,buildRound}=require('../site/engine.js');
let seed=12456;function rng(){seed=(Math.imul(seed,1664525)+1013904223)>>>0;return seed/4294967296;}
let cases=0,rounds=0;
for(let n=2;n<=32;n++)for(let k=0;k<10;k++){
 const s={players:Array.from({length:n},(_,i)=>({id:i+1,seed:i,dropped:false})),rounds:[]};
 for(let r=0;r<Math.min(5,n-1+n%2);r++){
  const active=s.players.filter(p=>!p.dropped);if(active.length<2)break;
  const rr=buildRound(s,rng),ids=rr.matches.flatMap(m=>[m.a,m.b].filter(x=>x!=null));
  assert.equal(new Set(ids).size,active.length);assert.deepEqual(ids.sort((a,b)=>a-b),active.map(p=>p.id));assert.equal(rr.matches.filter(m=>m.b===null).length,active.length%2);
  if(r===1)assert.equal(rr.matches.filter(m=>m.repeat).length,0,`unexpected second-round repeat n=${n}`);
  for(const m of rr.matches)if(m.b!=null){m.result=['a','b','draw'][Math.floor(rng()*3)];m.sideA=Math.floor(rng()*7);m.sideB=Math.floor(rng()*7)}
  s.rounds.push(rr);const st=stats(s);assert.equal([...st.values()].reduce((x,p)=>x+p.points,0),s.rounds.flatMap(x=>x.matches).reduce((x,m)=>x+(m.result==='draw'?2:3),0));const before=rank(s).map(x=>x.id);for(const m of rr.matches){m.sideA=0;m.sideB=6}assert.deepEqual(rank(s).map(x=>x.id),before);
  if(k%3===0&&r===1&&n>3)s.players[n-1].dropped=true;rounds++;
 }cases++;
}
const s={players:[{id:1,seed:1},{id:2,seed:2},{id:3,seed:3},{id:4,seed:4}],rounds:[{matches:[{a:1,b:2,result:'a'},{a:3,b:4,result:'draw'}]}]};const t=stats(s);assert.equal(t.get(1).points,3);assert.equal(t.get(3).points,1);assert.equal(t.get(1).omw,.25);assert.equal(t.get(2).omw,1);assert.equal(t.get(3).mwp,0);assert.equal(t.get(1).oomw,1);console.log(`${cases} tournaments / ${rounds} rounds: PASS (including draws, bye, drop, side independence)`);
