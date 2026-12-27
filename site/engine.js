'use strict';
const MAX=32;
const randomShuffle=(a,rng=Math.random)=>{a=[...a];for(let i=a.length-1;i>0;i--){const j=Math.floor(rng()*(i+1));[a[i],a[j]]=[a[j],a[i]];}return a;};
function activePlayers(s){return s.players.filter(p=>!p.dropped&&(p.joinRound||1)<=s.rounds.length+1);}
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
function optimalPairs(players,meet,rng=Math.random,casual=false){
 const p=randomShuffle(players,rng),n=p.length;if(!n)return [];if(n%2||n>MAX)throw Error('マッチング人数が範囲外です');
 const costs=Array.from({length:n},()=>Array(n));
 for(let i=0;i<n;i++)for(let j=i+1;j<n;j++){
  const a=p[i],b=p[j],gap=Math.abs(a.points-b.points);
  const repeats=meet.get(pairKey(a.id,b.id))||0;costs[i][j]=casual?[repeats>0?1:0,repeats,0,0,0,Math.floor(rng()*1000000)]:[repeats>0?1:0,gap,gap?1:0,Math.abs(Math.round((a.omw??0)*1e6)-Math.round((b.omw??0)*1e6)),Math.abs(Math.round((a.oomw??0)*1e6)-Math.round((b.oomw??0)*1e6)),Math.floor(rng()*1000000)];
 }
 if(n>20)return largePairs(p,costs);
 const memo=new Map([[0,{cost:[0,0,0,0,0,0],j:-1}]]);
 function solve(mask){const cached=memo.get(mask);if(cached)return cached;const bit=mask&-mask,i=31-Math.clz32(bit),rest=mask^bit;let best=null;
  for(let bits=rest;bits;bits&=bits-1){const b=bits&-bits,j=31-Math.clz32(b);const next=solve(rest^b).cost;const cost=costs[i][j].map((x,k)=>x+next[k]);if(!best||cmp(cost,best.cost)<0)best={cost,j};}
  memo.set(mask,best);return best;
 }
 let mask=(1<<n)-1;solve(mask);const out=[];while(mask){const bit=mask&-mask,i=31-Math.clz32(bit),j=memo.get(mask).j;out.push([p[i].id,p[j].id]);mask^=bit|(1<<j);}
 return out;
}
// Edmonds augmenting paths on the graph of previously unplayed pairs.
// Maximum cardinality guarantees the minimum possible number of repeat tables
// for this fixed player pool. The remaining lexicographic costs are locally optimized.
function freshMatching(costs,n){
 const adj=Array.from({length:n},(_,i)=>Array.from({length:n},(_,j)=>j).filter(j=>i!==j&&costs[Math.min(i,j)][Math.max(i,j)][0]===0).sort((a,b)=>cmp(costs[Math.min(i,a)][Math.max(i,a)],costs[Math.min(i,b)][Math.max(i,b)])));
 const match=Array(n).fill(-1);let parent,base,used,blossom;
 function lca(a,b){const seen=Array(n).fill(false);while(true){a=base[a];seen[a]=true;if(match[a]===-1)break;a=parent[match[a]];}while(true){b=base[b];if(seen[b])return b;b=parent[match[b]];}}
 function mark(v,b,child){while(base[v]!==b){blossom[base[v]]=blossom[base[match[v]]]=true;parent[v]=child;child=match[v];v=parent[match[v]];}}
 function path(root){used=Array(n).fill(false);parent=Array(n).fill(-1);base=Array.from({length:n},(_,i)=>i);const q=[root];used[root]=true;
  for(let h=0;h<q.length;h++){const v=q[h];for(const u of adj[v]){if(base[v]===base[u]||match[v]===u)continue;
    if(u===root||(match[u]!==-1&&parent[match[u]]!==-1)){const b=lca(v,u);blossom=Array(n).fill(false);mark(v,b,u);mark(u,b,v);for(let i=0;i<n;i++)if(blossom[base[i]]){base[i]=b;if(!used[i]){used[i]=true;q.push(i);}}}
    else if(parent[u]===-1){parent[u]=v;if(match[u]===-1)return u;used[match[u]]=true;q.push(match[u]);}
  }}return -1;
 }
 for(let i=0;i<n;i++)if(match[i]===-1){let v=path(i);while(v!==-1){const pv=parent[v],next=match[pv];match[v]=pv;match[pv]=v;v=next;}}
 return match;
}
function largePairs(p,costs){const n=p.length,match=freshMatching(costs,n),pairs=[],left=[];
 for(let i=0;i<n;i++)if(match[i]===-1)left.push(i);else if(i<match[i])pairs.push([i,match[i]]);
 const cost=([i,j])=>costs[Math.min(i,j)][Math.max(i,j)];const sum=(xs)=>xs.reduce((a,x)=>a.map((v,k)=>v+cost(x)[k]),[0,0,0,0,0,0]);
 while(left.length){const i=left.shift();let k=0;for(let j=1;j<left.length;j++)if(cmp(cost([i,left[j]]),cost([i,left[k]]))<0)k=j;pairs.push([i,left.splice(k,1)[0]]);}
 // Bounded two-table exchanges; never accept a worse lexicographic cost.
 for(let pass=0;pass<64;pass++){let best=null;for(let i=0;i<pairs.length;i++)for(let j=i+1;j<pairs.length;j++){
  const [a,b]=pairs[i],[c,d]=pairs[j],old=sum([pairs[i],pairs[j]]);for(const replacement of [[[a,c],[b,d]],[[a,d],[b,c]]]){const delta=sum(replacement).map((v,k)=>v-old[k]);if(cmp(delta,[0,0,0,0,0,0])<0&&(!best||cmp(delta,best.delta)<0))best={i,j,replacement,delta};}}
  if(!best)break;[pairs[best.i],pairs[best.j]]=best.replacement;
 }return pairs.map(([i,j])=>[p[i].id,p[j].id]);
}
function buildRound(s,rng=Math.random){
 const map=stats(s),active=activePlayers(s).map(p=>map.get(p.id));if(active.length<2)throw Error('対戦可能な参加者が2人未満です。');const number=s.rounds.length+1,meet=previousMeetings(s),casual=s.settings?.mode==='casual';let bye=null,pairs=[];
 if(number===1){const shuffled=randomShuffle(active,rng);if(shuffled.length%2)bye=shuffled.pop();for(let i=0;i<shuffled.length;i+=2)pairs.push([shuffled[i].id,shuffled[i+1].id]);}
 else{let pool=active;if(pool.length%2){const eligible=randomShuffle(pool,rng).sort((a,b)=>a.bye-b.bye||(casual?0:a.points-b.points||rounded(a.omw)-rounded(b.omw)||rounded(a.oomw)-rounded(b.oomw)));bye=eligible[0];pool=pool.filter(p=>p.id!==bye.id);}
  pairs=optimalPairs(pool,meet,rng,casual);if(casual)pairs=randomShuffle(pairs,rng);else pairs.sort((a,b)=>Math.max(map.get(b[0]).points,map.get(b[1]).points)-Math.max(map.get(a[0]).points,map.get(a[1]).points));}
 const matches=pairs.map(([a,b],i)=>({table:i+1,a,b,result:null,sideA:null,sideB:null,repeat:(meet.get(pairKey(a,b))||0)>0}));if(bye)matches.push({table:null,a:bye.id,b:null,result:'bye',sideA:null,sideB:null,repeat:false});return {number,matches};
}

if(typeof module!=="undefined")module.exports={stats,rank,buildRound,optimalPairs,freshMatching};
