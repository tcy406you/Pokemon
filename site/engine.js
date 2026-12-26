'use strict';
const MAX=20;
const randomShuffle=(a,rng=Math.random)=>{a=[...a];for(let i=a.length-1;i>0;i--){const j=Math.floor(rng()*(i+1));[a[i],a[j]]=[a[j],a[i]];}return a;};
function activePlayers(s){return s.players.filter(p=>!p.dropped);}
function stats(s){
 const map=new Map(s.players.map(p=>[p.id,{...p,w:0,l:0,d:0,bye:0,points:0,played:0,mwp:null,omw:null,oomw:null,opps:[]}])) ;
 for(const r of s.rounds)for(const m of r.matches){
  if(m.result===null)continue;const a=map.get(m.a),b=m.b===null?null:map.get(m.b);
  if(!a)continue;if(!b){a.bye++;a.points+=3;continue;}
  a.played++;b.played++;a.opps.push(b.id);b.opps.push(a.id);
  if(m.result==='a'){a.w++;b.l++;a.points+=3;}else if(m.result==='b'){b.w++;a.l++;b.points+=3;}else if(m.result==='draw'){a.d++;b.d++;a.points++;b.points++;}
 }
 for(const p of map.values())p.mwp=p.played?p.w/p.played:null;
 const avg=a=>a.length?a.reduce((x,y)=>x+y,0)/a.length:null;
 for(const p of map.values())p.omw=avg(p.opps.map(id=>Math.max(.25,map.get(id).mwp??.25)));
 for(const p of map.values())p.oomw=avg(p.opps.map(id=>map.get(id).omw).filter(v=>v!==null));
 return map;
}
const rounded=v=>v===null?-1:Math.round(v*1e9);
function rank(s,map=stats(s)){
 const compare=(a,b)=>b.points-a.points||rounded(b.omw)-rounded(a.omw)||rounded(b.oomw)-rounded(a.oomw);
 const arr=[...map.values()].sort((a,b)=>compare(a,b)||a.seed-b.seed);
 // Direct encounter only when exactly two players are tied; avoids non-transitive sorting.
 for(let i=0;i<arr.length;){let j=i+1;while(j<arr.length&&compare(arr[i],arr[j])===0)j++;
  if(j-i===2){const a=arr[i],b=arr[i+1];let balance=0;for(const r of s.rounds)for(const m of r.matches){if(m.a===a.id&&m.b===b.id){balance+=(m.result==='a'?1:m.result==='b'?-1:0);}else if(m.a===b.id&&m.b===a.id){balance+=(m.result==='b'?1:m.result==='a'?-1:0);}}if(balance<0)[arr[i],arr[i+1]]=[arr[i+1],arr[i]];}
  i=j;
 }
 return arr;
}
function previousMeetings(s){const counts=new Map();for(const r of s.rounds)for(const m of r.matches){if(m.b===null)continue;const k=pairKey(m.a,m.b);counts.set(k,(counts.get(k)||0)+1);}return counts;}
function pairKey(a,b){return a<b?a+':'+b:b+':'+a;}
function cmp(a,b){for(let i=0;i<a.length;i++){const diff=a[i]-b[i];if(diff!==0)return diff;}return 0;}
// Exact minimum lexicographic cost perfect matching using bitmask dynamic programming.
// Repeated pairs, score gap, number of cross-score tables, OMW gap, OOMW gap, random tiebreak.
function optimalPairs(players,meet,rng=Math.random){
 const p=randomShuffle(players,rng),n=p.length;if(!n)return [];if(n%2||n>MAX)throw Error('マッチング人数が範囲外です');
 const costs=Array.from({length:n},()=>Array(n));
 for(let i=0;i<n;i++)for(let j=i+1;j<n;j++){
  const a=p[i],b=p[j],gap=Math.abs(a.points-b.points);
  costs[i][j]=[(meet.get(pairKey(a.id,b.id))||0)>0?1:0,gap,gap?1:0,Math.abs(Math.round((a.omw??0)*1e6)-Math.round((b.omw??0)*1e6)),Math.abs(Math.round((a.oomw??0)*1e6)-Math.round((b.oomw??0)*1e6)),Math.floor(rng()*1000000)];
 }
 const memo=new Map([[0,{cost:[0,0,0,0,0,0],j:-1}]]);
 function solve(mask){const cached=memo.get(mask);if(cached)return cached;const bit=mask&-mask,i=31-Math.clz32(bit),rest=mask^bit;let best=null;
  for(let bits=rest;bits;bits&=bits-1){const b=bits&-bits,j=31-Math.clz32(b);const next=solve(rest^b).cost;const cost=costs[i][j].map((x,k)=>x+next[k]);if(!best||cmp(cost,best.cost)<0)best={cost,j};}
  memo.set(mask,best);return best;
 }
 let mask=(1<<n)-1;solve(mask);const out=[];while(mask){const bit=mask&-mask,i=31-Math.clz32(bit),j=memo.get(mask).j;out.push([p[i].id,p[j].id]);mask^=bit|(1<<j);}
 return out;
}
function buildRound(s,rng=Math.random){
 const map=stats(s),active=activePlayers(s).map(p=>map.get(p.id));if(active.length<2)throw Error('対戦可能な参加者が2人未満です。');const number=s.rounds.length+1,meet=previousMeetings(s);let bye=null,pairs=[];
 if(number===1){const shuffled=randomShuffle(active,rng);if(shuffled.length%2)bye=shuffled.pop();for(let i=0;i<shuffled.length;i+=2)pairs.push([shuffled[i].id,shuffled[i+1].id]);}
 else{let pool=active;if(pool.length%2){const eligible=randomShuffle(pool,rng).sort((a,b)=>a.bye-b.bye||a.points-b.points||rounded(a.omw)-rounded(b.omw)||rounded(a.oomw)-rounded(b.oomw));bye=eligible[0];pool=pool.filter(p=>p.id!==bye.id);}
  pairs=optimalPairs(pool,meet,rng);pairs.sort((a,b)=>Math.max(map.get(b[0]).points,map.get(b[1]).points)-Math.max(map.get(a[0]).points,map.get(a[1]).points));}
 const matches=pairs.map(([a,b],i)=>({table:i+1,a,b,result:null,sideA:null,sideB:null,repeat:(meet.get(pairKey(a,b))||0)>0}));if(bye)matches.push({table:null,a:bye.id,b:null,result:'bye',sideA:null,sideB:null,repeat:false});return {number,matches};
}

if(typeof module!=="undefined")module.exports={stats,rank,buildRound,optimalPairs};
