import{A as e,An as t,C as n,Cn as r,Dn as i,En as a,I as o,In as s,It as c,Jt as l,L as u,Mn as d,Nn as f,On as p,Qt as m,Rn as h,S as g,T as _,Tn as v,Ut as y,Yt as b,Zt as x,a as S,b as C,c as w,d as T,dt as E,en as D,ft as O,hn as k,i as A,jn as j,k as M,kn as N,l as ee,lt as P,m as te,mn as F,n as ne,nn as I,o as re,on as L,qt as ie,r as ae,s as R,t as z,tn as B,u as oe,un as se,w as ce,wn as le,x as V}from"./lib.CTpKL0oe.js";import{$t as ue,A as de,B as fe,C as pe,Ci as me,Cr as H,D as he,Di as ge,Dr as _e,E as ve,F as ye,Gt as be,H as xe,Hi as Se,Ht as Ce,I as we,Ir as Te,L as Ee,M as De,N as Oe,Nn as ke,O as Ae,P as je,Pt as Me,Si as Ne,St as Pe,Tr as Fe,U as Ie,V as Le,Wt as Re,Xn as ze,Xt as Be,Zn as Ve,Zr as He,Zt as Ue,_i as We,a as Ge,br as Ke,c as qe,cr as Je,dr as Ye,gi as Xe,hi as Ze,j as Qe,k as $e,mi as et,mt as tt,on as nt,vi as rt,wi as it,yr as at,z as ot,zn as st,zt as ct}from"./index.es.vhTp0__r.js";import{a as lt,n as ut,t as dt}from"./react-dom.BH9qtNIU.js";import{T as ft,_ as pt,a as mt,c as ht,d as gt,f as _t,g as vt,h as yt,i as U,l as bt,m as xt,n as St,o as W,p as Ct,r as wt,s as Tt,t as Et,u as Dt,x as Ot,y as kt}from"./inline-editor-ui.BeMQv_yy.js";var At=c;function jt(e){let{char:t,allowSpaces:n,allowToIncludeChar:r,allowedPrefixes:i,startOfLine:a,$position:o}=e,s=n&&!r,c=F(t),l=RegExp(`\\s${c}$`),u=a?`^`:``,d=r?``:c,f=RegExp(s?`${u}${c}.*?(?=\\s${d}|$)`:`${u}(?:^)?${c}[^\\s${d}]*`,`gm`),p=o.nodeBefore?.isText&&o.nodeBefore.text;if(!p)return null;let m=o.pos-p.length,h=Array.from(p.matchAll(f)).pop();if(!h||h.input===void 0||h.index===void 0)return null;let g=h.input.slice(Math.max(0,h.index-1),h.index),_=RegExp(`^[${i?.join(``)}\0]?$`).test(g);if(i!==null&&!_)return null;let v=m+h.index,y=v+h[0].length;return s&&l.test(p.slice(y-1,y+1))&&(h[0]+=` `,y+=1),v<o.pos&&y>=o.pos?{range:{from:v,to:y},query:h[0].slice(t.length),text:h[0]}:null}function Mt(e){return e.docChanged?e.steps.some(e=>{let t=e.slice;if(!t?.content)return!1;let n=t.content.textBetween(0,t.content.size,`
`);return/\s/.test(n)}):!1}function Nt(e){return()=>{let t=e.state.selection.$anchor.pos,{top:n,right:r,bottom:i,left:a}=e.view.coordsAtPos(t);try{return new DOMRect(a,n,r-a,i-n)}catch{return null}}}function Pt(e,t,n,r){return n?()=>{let n=r.getState(e.state)?.decorationId;return t.dom.querySelector(`[data-decoration-id="${n}"]`)?.getBoundingClientRect()||null}:Nt(e)}function Ft({match:e,dismissedRange:t,state:n,transaction:r,editor:i,shouldResetDismissed:a,effectiveAllowSpaces:o}){return a?.({editor:i,state:n,range:t,match:e,transaction:r,allowSpaces:o})?!1:o?e.range.from===t.from:e.range.from===t.from&&!Mt(r)}function It({view:e,pluginKeyRef:t}){let n=e.state.tr.setMeta(t,{exit:!0});e.dispatch(n)}function Lt({pluginKey:e,decorationTag:t,decorationClass:n,decorationContent:i,decorationEmptyClass:a,renderer:o,dispatchExit:s}){return{handleKeyDown(t,n){var r;let i=e.getState(t.state);if(!i.active)return!1;if(n.key===`Escape`||n.key===`Esc`){var a;return o==null||(a=o.onKeyDown)==null||a.call(o,{view:t,event:n,range:i.range}),s(t),!0}return(o==null||(r=o.onKeyDown)==null?void 0:r.call(o,{view:t,event:n,range:i.range}))||!1},decorations(o){let{active:s,range:c,decorationId:l,query:u}=e.getState(o);if(!s)return null;let d=!u?.length,f=[n];return d&&f.push(a),le.create(o.doc,[r.inline(c.from,c.to,{nodeName:t,class:f.join(` `),"data-decoration-id":l||void 0,"data-decoration-content":i})])}}}function Rt({editor:e,char:t,effectiveAllowSpaces:n,allowToIncludeChar:r,allowedPrefixes:i,startOfLine:a,findSuggestionMatch:o,allow:s,shouldShow:c,shouldKeepDismissed:l,pluginKey:u}){return{init(){return{active:!1,range:{from:0,to:0},query:null,text:null,composing:!1,dismissedRange:null}},apply(d,f,p,m){let{isEditable:h}=e,{composing:g}=e.view,{selection:_}=d,{empty:v,from:y}=_,b={...f},x=d.getMeta(u);if(x&&x.exit)return b.active=!1,b.decorationId=null,b.range={from:0,to:0},b.query=null,b.text=null,b.dismissedRange=f.active?{...f.range}:f.dismissedRange,b;if(b.composing=g,d.docChanged&&b.dismissedRange!==null&&(b.dismissedRange={from:d.mapping.map(b.dismissedRange.from),to:d.mapping.map(b.dismissedRange.to)}),h&&(v||e.view.composing)){(y<f.range.from||y>f.range.to)&&!g&&!f.composing&&(b.active=!1);let u=o({char:t,allowSpaces:n,allowToIncludeChar:r,allowedPrefixes:i,startOfLine:a,$position:_.$from}),p=`id_${Math.floor(Math.random()*0xffffffff)}`;u&&s({editor:e,state:m,range:u.range,isActive:f.active})&&(!c||c({editor:e,range:u.range,query:u.query,text:u.text,transaction:d}))?(b.dismissedRange!==null&&!l({match:u,dismissedRange:b.dismissedRange,state:m,transaction:d})&&(b.dismissedRange=null),b.dismissedRange===null?(b.active=!0,b.decorationId=f.decorationId||p,b.range=u.range,b.query=u.query,b.text=u.text):b.active=!1):(u||(b.dismissedRange=null),b.active=!1)}else b.active=!1;return b.active||(b.decorationId=null,b.range={from:0,to:0},b.query=null,b.text=null),b}}}function zt({editor:e,items:t}){let n=null,r=null,i=null,a=()=>{r!==null&&(clearTimeout(r),r=null),i?.(),i=null},o=e=>new Promise(t=>{i=t,r=setTimeout(()=>{r=null;let e=i;i=null,e?.()},e)}),s=()=>{n?.abort(),a(),n=null};return{abort:s,fetch:async(r,i)=>{s(),n=new AbortController;let a=n;if(i>0&&await o(i),n!==a||a.signal.aborted)return{status:`aborted`};try{let i=await t({editor:e,query:r,signal:a.signal});return n!==a||a.signal.aborted?{status:`aborted`}:{status:`resolved`,items:i}}catch{return n!==a||a.signal.aborted?{status:`aborted`}:{status:`error`}}}}}function Bt({placement:e,offset:t,flip:n,floatingUi:r}){var i;let a=[ge({mainAxis:t.mainAxis??4,crossAxis:t.crossAxis??0})];return n&&a.push(it()),r!=null&&(i=r.middleware)!=null&&i.length&&a.push(...r.middleware),{placement:e,strategy:r?.strategy??`absolute`,middleware:a}}function Vt(e){if(e instanceof HTMLElement)return e;if(typeof e==`string`)try{let t=document.querySelector(e);if(t)return t}catch{return document.body}return document.body}function Ht({getReferenceRect:e,contextElement:t,config:n,container:r,dismissOnOutsideClick:i,dismiss:a}){return(o,s={})=>{let c={getBoundingClientRect:()=>e()??new DOMRect,contextElement:t},l=!1,u=!o.isConnected;u&&Vt(r).appendChild(o),s.onPosition||(o.style.visibility=`hidden`,o.style.width=`max-content`);let d=Ne(c,o,()=>{me(c,o,{placement:n.placement,strategy:n.strategy,middleware:n.middleware}).then(({x:e,y:t,placement:n,strategy:r})=>{s.onPosition?s.onPosition({x:e,y:t,placement:n,strategy:r}):(Object.assign(o.style,{position:r,left:`${e}px`,top:`${t}px`}),l||(l=!0,o.style.visibility=``))})},s.autoUpdate),f;return i&&(f=e=>{let n=e.target;!(n instanceof Node)||o.contains(n)||t.contains(n)||a()},document.addEventListener(`pointerdown`,f,!0)),()=>{d(),f&&document.removeEventListener(`pointerdown`,f,!0),u&&o.remove()}}}function Ut({editor:e,pluginKey:t,items:n,renderer:r,minQueryLength:i,debounce:a,initialItems:o,placement:s,offset:c,container:l,flip:u,floatingUi:d,dismissOnOutsideClick:f,command:p,clientRectFor:m,dispatchExit:h}){let g,_=zt({editor:e,items:n}),v=Bt({placement:s,offset:c,flip:u,floatingUi:d});function y(e,t){switch(e){case`started`:var n;r==null||(n=r.onStart)==null||n.call(r,t);break;case`updated`:var i;r==null||(i=r.onUpdate)==null||i.call(r,t);break;case`stopped`:var a;r==null||(a=r.onExit)==null||a.call(r,t)}}return{update:async(n,d)=>{let b=t.getState(d),x=t.getState(n.state);if(!b||!x)return;let S=null,C=b.query!==x.query,w=b.text!==x.text,T=b.range.from!==x.range.from||b.range.to!==x.range.to,E=C||w||T;if(!b.active&&x.active)S=`started`;else if(b.active&&!x.active)S=`stopped`;else if(x.active&&E)S=`updated`;else return;let D=S===`stopped`?b:x,O=n.dom.querySelector(`[data-decoration-id="${D.decorationId}"]`),k=m(n,O),A=i===0||(D.query?D.query.length>=i:!1),j=(S===`started`||S===`updated`)&&A;if(g={editor:e,range:D.range,query:D.query||``,text:D.text||``,items:o??[],command:t=>p({editor:e,range:D.range,props:t}),decorationNode:O,clientRect:k,loading:j,placement:s,offset:{mainAxis:c.mainAxis??4,crossAxis:c.crossAxis??0},container:l,flip:u,floatingUi:v,mount:Ht({getReferenceRect:k,contextElement:n.dom,config:v,container:l,dismissOnOutsideClick:f,dismiss:()=>h(e.view)})},S===`started`){var M;r==null||(M=r.onBeforeStart)==null||M.call(r,g)}if(S===`updated`){var N;r==null||(N=r.onBeforeUpdate)==null||N.call(r,g)}if(S===`started`&&y(S,g),S===`started`||S===`updated`){if(!j)_.abort(),g={...g,items:o??[],loading:!1};else{g={...g,items:o??[],loading:!0},S=`updated`,y(S,g);let e=await _.fetch(D.query||``,a);if(e.status===`aborted`)return;if(!t.getState(n.state)?.active){_.abort();return}g=e.status===`resolved`?{...g,items:e.items,loading:!1}:{...g,loading:!1}}}S===`stopped`?(_.abort(),y(S,g),g=void 0):S===`updated`&&y(S,g)},destroy:()=>{var e;_.abort(),g&&(r==null||(e=r.onExit)==null||e.call(r,g))}}}var Wt=new f(`suggestion`);function Gt({pluginKey:e=Wt,editor:t,char:n=`@`,allowSpaces:r=!1,allowToIncludeChar:i=!1,allowedPrefixes:a=[` `],startOfLine:o=!1,decorationTag:s=`span`,decorationClass:c=`suggestion`,decorationContent:l=``,decorationEmptyClass:u=`is-empty`,command:f=()=>null,items:p=()=>[],minQueryLength:m=0,debounce:h=0,initialItems:g,placement:_=`bottom-start`,offset:v={},container:y,flip:b=!0,floatingUi:x,dismissOnOutsideClick:S=!0,render:C=()=>({}),allow:w=()=>!0,findSuggestionMatch:T=jt,shouldShow:E,shouldResetDismissed:D}){let O=C?.(),k=r&&!i,A=(n,r)=>Pt(t,n,r,e);function j(e){return Ft({...e,editor:t,shouldResetDismissed:D,effectiveAllowSpaces:k})}let M=t=>It({view:t,pluginKeyRef:e});return new d({key:e,view:()=>Ut({editor:t,pluginKey:e,items:p,renderer:O,minQueryLength:m,debounce:h,initialItems:g,placement:_,offset:v,container:y,flip:b,floatingUi:x,dismissOnOutsideClick:S,command:f,clientRectFor:A,dispatchExit:M}),state:Rt({editor:t,char:n,effectiveAllowSpaces:k,allowToIncludeChar:i,allowedPrefixes:a,startOfLine:o,findSuggestionMatch:T,allow:w,shouldShow:E,shouldKeepDismissed:j,pluginKey:e}),props:Lt({pluginKey:e,decorationTag:s,decorationClass:c,decorationContent:l,decorationEmptyClass:u,renderer:O,dispatchExit:M})})}function Kt(e,t=Wt){let n=e.state.tr.setMeta(t,{exit:!0});e.dispatch(n)}var qt=Gt,G=lt(ut(),1),Jt=[[`heading1`,1],[`heading2`,2],[`heading3`,3],[`heading4`,4],[`heading5`,5],[`heading6`,6]],Yt=[{id:`paragraph`,label:`Paragraph`,icon:he},{id:`heading1`,label:`Heading 1`,icon:ye,markdown:`#`},{id:`heading2`,label:`Heading 2`,icon:De,markdown:`##`},{id:`heading3`,label:`Heading 3`,icon:Oe,markdown:`###`},{id:`heading4`,label:`Heading 4`,icon:we,markdown:`####`},{id:`heading5`,label:`Heading 5`,icon:Ee,markdown:`#####`},{id:`heading6`,label:`Heading 6`,icon:je,markdown:`######`},{id:`bulletList`,label:`Bullet List`,icon:Ce,markdown:`-`},{id:`orderedList`,label:`Numbered List`,icon:ct,markdown:`1.`},{id:`blockquote`,label:`Quote`,icon:tt,markdown:`>`},{id:`codeBlock`,label:`Code Block`,icon:Ve,markdown:"```"}];function Xt(e){return Yt.filter(t=>![`heading4`,`heading5`,`heading6`].includes(t.id)||t.id===e)}function Zt(e){return e===`bulletList`||e===`orderedList`}function Qt(e){let{selection:t}=e.state;if(t instanceof j){let{name:e}=t.node.type;if(e===`bulletList`||e===`orderedList`)return e}let{$from:n,$to:r}=t;for(let e=n.sharedDepth(r.pos);e>0;e--){let{name:t}=n.node(e).type;if(t===`bulletList`||t===`orderedList`)return t}}function $t(e){if(e.isActive(`codeBlock`))return`codeBlock`;let t=Qt(e);if(t)return t;if(e.isActive(`blockquote`))return`blockquote`;for(let[t,n]of Jt)if(e.isActive(`heading`,{level:n}))return t;return e.isActive(`paragraph`)?`paragraph`:void 0}function en(e){let{state:t}=e;if(!e.isEditable)return!1;let n=!1,r=!1;return t.doc.nodesBetween(t.selection.from,t.selection.to,e=>(e.isTextblock?n=!0:e.isAtom&&(r=!0),!e.isTextblock)),n&&!r}function tn(e){for(let t=e.depth-1;t>0;t--){let{name:n}=e.node(t).type;if(n===`listItem`||n===`blockquote`)return t}return null}function nn(e,t,n){let r=e.resolve(t);for(let e=r.sharedDepth(n);e>0;e--){let{name:t}=r.node(e).type;if(t===`bulletList`||t===`orderedList`)return r.before(e)}return null}function rn(e,n,r){return r(t.create({doc:e.doc,selection:n}),t=>{for(let n of t.steps)e.step(n)})}function an(e,t,n,r,i={}){e.setBlockType(t,n,r,e=>r.spec.attrs?.textAlign&&e.attrs.textAlign!==void 0?{...i,textAlign:e.attrs.textAlign}:i)}function on(e,t,n){let r=e.doc.resolve(t);for(let t=r.depth;t>0;t--){if(r.node(t).type!==n)continue;let i=r.after(t),a=e.doc.resolve(i).nodeAfter,o=typeof a?.attrs.start==`number`&&a.attrs.start!==1;a?.type===n&&!o&&h(e.doc,i)&&e.join(i);let s=r.before(t);e.doc.resolve(s).nodeBefore?.type===n&&h(e.doc,s)&&e.join(s);return}}function sn(e,t){let{selection:n}=e,{schema:r}=e.doc.type,o=[];e.doc.nodesBetween(n.from,n.to,(e,t)=>!e.isTextblock||(o.push(t+1),!1));let c=o[0],l=o.at(-1);if(c===void 0||l===void 0)return!1;let u=e.steps.length,d=t=>e.mapping.slice(u).map(t),f=Zt(t)?r.nodes[t]:void 0,m=f?nn(e.doc,c,l):null;if(f&&m!==null)e.setNodeMarkup(m,f);else{for(let t of o)for(let n=0;n<32;n++){let n=e.doc.resolve(d(t)),a=tn(n);if(a===null)break;let o=n.node(a).type.name===`listItem`?v(r.nodes.listItem):i;if(!rn(e,s.create(e.doc,n.pos),o))break}let n=d(c),u=d(l),m=Jt.find(([e])=>e===t)?.[1],h=o.some(t=>tn(e.doc.resolve(d(t)))!==null);if((m!==void 0||t===`codeBlock`)&&h)return!0;m===void 0?t===`codeBlock`?e.setBlockType(n,u,r.nodes.codeBlock):t===`paragraph`?an(e,n,u,r.nodes.paragraph):(e.setBlockType(n,u,r.nodes.paragraph),rn(e,s.create(e.doc,d(c),e.doc.resolve(d(l)).end()),f?a(f):p(r.nodes.blockquote))):an(e,n,u,r.nodes.heading,{level:m})}return f&&on(e,d(c),f),e.setSelection(s.between(e.doc.resolve(d(n.anchor)),e.doc.resolve(d(n.head)))),!0}function cn(e,t,n){if(!e.isEditable)return;let r=$t(e)===t,i=e.chain().focus();n&&i.deleteRange(n),r||i.command(({tr:e})=>sn(e,t)),i.run()}var K=Se(),ln=`/_emdash/api`,un=`/_emdash/admin/media`,q=9,dn=3,fn=50,pn=240,mn=8,hn=600,gn=/auto|scroll|overlay/,_n=new Set([`ArrowUp`,`ArrowDown`,`ArrowLeft`,`ArrowRight`,`PageUp`,`PageDown`,`Home`,`End`,` `]),J={id:`local`,name:`Library`};function vn(e){return typeof e==`object`&&!!e}function Y(e){return typeof e==`string`&&e.trim()?e:void 0}function yn(e){return typeof e==`number`&&Number.isFinite(e)&&e>0?e:null}async function bn(e,t){let n=await fetch(e,{credentials:`same-origin`,headers:{"X-EmDash-Request":`1`},signal:t});if(!n.ok)throw Error(`Media request failed with status ${n.status}`);let r=await n.json();if(!vn(r)||!vn(r.data))throw Error(`Unexpected media response`);return r.data}function xn(e,t){return!e.startsWith(`/_emdash/api/media/file/`)||t===`image/svg+xml`?e:`/_image?${new URLSearchParams({href:new URL(e,window.location.origin).href,w:String(pn),f:`webp`})}`}function Sn(e,t){e.dataset.original===void 0&&t&&(e.dataset.original=``,e.src=t)}function Cn(e,t){if(!vn(e))return null;let n=Y(e.id);if(!n)return null;let r=vn(e.meta)?e.meta:{},i=t.id===J.id,a=Y(e.storageKey),o=(i?Y(e.url)??(a&&`/_emdash/api/media/file/${a}`):Y(e.previewUrl))??``;return{id:n,name:Y(e.filename)??``,thumbnail:i?xn(o,Y(e.mimeType)??``):o,original:o,chosen:{src:o,alt:Y(e.alt)?.trim()??null,mediaId:n,provider:i?`local`:t.id===`external-url`?`external`:t.id,width:yn(e.width),height:yn(e.height),blurhash:Y(e.blurhash)??Y(r.blurhash)??null,dominantColor:Y(e.dominantColor)??Y(r.dominantColor)??null}}}async function wn(e,t,n){let r=e.id===J.id,i=new URLSearchParams({mimeType:`image/`}),a;r?(i.set(`page`,String(t)),i.set(`limit`,String(q)),a=`${ln}/media?${i}`):(i.set(`limit`,String(fn)),a=`${ln}/media/providers/${encodeURIComponent(e.id)}?${i}`);let o=await bn(a,n),s=(Array.isArray(o.items)?o.items:[]).flatMap(t=>Cn(t,e)??[]);return{sourceId:e.id,page:r?t:1,images:s,total:r&&typeof o.totalCount==`number`?o.totalCount:s.length,more:!r&&Y(o.nextCursor)!==void 0}}function Tn(){let[e,t]=G.useState([J]);return G.useEffect(()=>{let e=new AbortController;return(async()=>{try{let n=await bn(`${ln}/media/providers`,e.signal),r=(Array.isArray(n.items)?n.items:[]).flatMap(e=>{if(!vn(e))return[];let t=Y(e.id),n=vn(e.capabilities)?e.capabilities:{};return!t||t===J.id||n.browse===!1?[]:[{id:t,name:Y(e.name)??t}]});!e.signal.aborted&&r.length>0&&t([J,...r])}catch{}})(),()=>e.abort()},[]),e}function En(e,t){let[n,r]=G.useState(0),[i,a]=G.useState(null),o=e.id===J.id,s=[e.id,o?t:1,n].join(`
`);G.useEffect(()=>{let n=new AbortController;return(async()=>{try{let r=await wn(e,t,n.signal);n.signal.aborted||a({key:s,listing:r})}catch{if(n.signal.aborted)return;a(e=>({key:s,listing:e?.listing,failed:!0}))}})(),()=>n.abort()},[s]);let c=i?.listing?.sourceId===e.id?i.listing:void 0,l=c!==void 0&&(!o||c.page===t);return{listing:c,loading:i?.key!==s,failed:i?.key===s&&i.failed===!0&&!l,retry:()=>r(e=>e+1)}}function Dn(e,t,n,r){let i=Math.abs(r)>=Math.abs(n);for(let n=e instanceof Element?e:null;n&&n!==t;n=n.parentElement){let e=getComputedStyle(n);if(i?gn.test(e.overflowY)&&n.scrollHeight>n.clientHeight:gn.test(e.overflowX)&&n.scrollWidth>n.clientWidth)return!0}return!1}function On({icon:e,title:t,detail:n,children:r}){return(0,K.jsxs)(`div`,{className:`emdash-inline-ui-picker-message`,children:[(0,K.jsx)(e,{"aria-hidden":`true`}),(0,K.jsx)(`strong`,{children:t}),n&&(0,K.jsx)(`span`,{children:n}),r]})}function kn({uiRoot:e,reference:t,origin:n,gap:r,label:i,current:a,fromToolbar:o=!1,onChoose:s,onClose:c}){let l=G.useRef(null),u=G.useRef(!1),d=G.useRef(null),f=G.useRef(c);f.current=c;let p=G.useId(),m=Tn(),[h,g]=G.useState(J.id),_=m.find(e=>e.id===h)??J,v=_.id===J.id,y=_.id,[b,x]=G.useState({view:y,page:1}),S=b.view===y?b.page:1,{listing:C,loading:w,failed:T,retry:E}=En(_,S),D=G.useRef(E);D.current=E,G.useEffect(()=>{let e=()=>{document.visibilityState===`visible`&&D.current()};return document.addEventListener(`visibilitychange`,e),()=>document.removeEventListener(`visibilitychange`,e)},[]);let O=C?.total??0,k=Math.max(1,Math.ceil(O/q)),A=Math.min(S,k),j=v?C?.page??A:A,M=C?v?C.images:C.images.slice((j-1)*q,j*q):[],N=(j-1)*q,ee=!C||M.length===0&&O>0,P=!T&&!ee&&O>0;G.useEffect(()=>{v&&C&&!w&&C.page>k&&x({view:y,page:k})},[v,C,w,k,y]);let te=`${y}\n${j}`,[F,ne]=G.useState({view:te,index:-1}),I=F.view===te&&F.index<M.length?F.index:-1,re=e=>ne({view:te,index:e}),[L,ie]=G.useState(null),{refs:ae,elements:R,floatingStyles:z,middlewareData:B,isPositioned:oe}=Ot({open:!0,placement:`bottom-start`,strategy:`fixed`,transform:!1,middleware:[Xe(r),et({padding:8}),We({padding:8}),rt({padding:8,apply:({availableHeight:e,elements:{floating:t}})=>{t.style.maxHeight=`${Math.max(0,e)}px`}}),xt(n)],whileElementsMounted:Ne});G.useLayoutEffect(()=>ae.setPositionReference(t),[t,ae]);let se=G.useRef(!1);G.useEffect(()=>{let e=l.current;oe&&e&&(se.current&&document.activeElement!==document.body||(se.current=!0,e.focus({preventScroll:!0})),P&&!w&&document.activeElement===e&&e.querySelector(`[data-index="0"]`)?.focus({preventScroll:!0}))},[oe,P,w,te]),G.useEffect(()=>{let e=t.getBoundingClientRect(),n=0,r=window.matchMedia?.(`(pointer: coarse)`).matches===!0,i=0,a=()=>{r&&(i=performance.now()+hn)};a();let o=()=>{n=0;let r=t.getBoundingClientRect();if(performance.now()<i)e=r;else if(Math.abs(r.top-e.top)>mn||Math.abs(r.left-e.left)>mn){let e=document.activeElement,t=e===document.body||l.current?.contains(e);f.current(t?`scroll`:`blur`)}},s=e=>{e.target instanceof Node&&l.current?.contains(e.target)||(n||=requestAnimationFrame(o))},c=()=>{performance.now()<i&&a()},u=e=>{e.target instanceof HTMLInputElement&&l.current?.contains(e.target)&&a()};return document.addEventListener(`scroll`,s,{capture:!0,passive:!0}),document.addEventListener(`focusin`,u),document.addEventListener(`focusout`,u),window.addEventListener(`resize`,c),window.visualViewport?.addEventListener(`resize`,c),()=>{document.removeEventListener(`scroll`,s,{capture:!0}),document.removeEventListener(`focusin`,u),document.removeEventListener(`focusout`,u),window.removeEventListener(`resize`,c),window.visualViewport?.removeEventListener(`resize`,c),cancelAnimationFrame(n)}},[t]),G.useEffect(()=>{let e=R.floating;if(!e)return;let t=null,n=t=>{t.ctrlKey||Dn(t.target,e,t.deltaX,t.deltaY)||t.preventDefault()},r=e=>{let n=e.touches[0];t=n?{x:n.clientX,y:n.clientY}:null},i=n=>{let r=n.touches[0];if(!r||!t||n.touches.length>1)return;let i=r.clientX-t.x,a=r.clientY-t.y;Dn(n.target,e,i,a)||n.preventDefault()};return e.addEventListener(`wheel`,n,{passive:!1}),e.addEventListener(`touchstart`,r,{passive:!0}),e.addEventListener(`touchmove`,i,{passive:!1}),()=>{e.removeEventListener(`wheel`,n),e.removeEventListener(`touchstart`,r),e.removeEventListener(`touchmove`,i)}},[R.floating]),G.useEffect(()=>{let t=!1,n=n=>{let r=l.current,i=n.target instanceof Node?n.target:null,a=!(i&&r?.contains(i));u.current=a,t=n.pointerType!==`mouse`&&!(i&&e.contains(i)),a&&!r?.contains(document.activeElement)&&f.current(`blur`)},r=()=>{let e=document.activeElement;t&&e instanceof HTMLElement&&l.current?.contains(e)&&e.blur()};return document.addEventListener(`pointerdown`,n,!0),document.addEventListener(`pointerup`,r,!0),()=>{document.removeEventListener(`pointerdown`,n,!0),document.removeEventListener(`pointerup`,r,!0)}},[e]);let ce=e=>{let t=e.relatedTarget;t instanceof Node&&e.currentTarget.contains(t)||(t instanceof Node||u.current?c(`blur`):document.hasFocus()&&queueMicrotask(()=>{let e=l.current,t=document.activeElement;e?.isConnected&&!e.contains(t)&&(t&&t!==document.body?f.current(`blur`):e.focus({preventScroll:!0}))}))},le=e=>{re(e),l.current?.querySelector(`[data-index="${e}"]`)?.focus()},V=e=>{ie(null);let t=Math.min(Math.max(1,Math.round(e)),k);if(!Number.isFinite(t)||t===A)return;let n=document.activeElement;n instanceof HTMLElement&&(n.dataset.index!==void 0||n.tagName===`BUTTON`&&n.closest(`.emdash-inline-ui-pagination`)&&(t===1||t===k))&&l.current?.focus({preventScroll:!0}),x({view:y,page:t})},ue=(e,t)=>{e.id!==_.id&&(t.focus(),g(e.id))},de=()=>{l.current?.focus({preventScroll:!0}),E()},fe=e=>{if(e.nativeEvent.isComposing)return;if(e.repeat&&e.key===`Enter`&&e.target instanceof HTMLElement&&e.target.dataset.index!==void 0){e.preventDefault();return}if(e.key===`Escape`){e.preventDefault(),c(`escape`);return}if(e.key===`Tab`){let t=[...e.currentTarget.querySelectorAll(`input, button, a[href]`)].filter(e=>e.tabIndex>=0&&!e.matches(`:disabled`));e.preventDefault();let n=t.findIndex(e=>e===document.activeElement);t[e.shiftKey?n<=0?t.length-1:n-1:(n+1)%t.length]?.focus();return}if(e.altKey||e.ctrlKey||e.metaKey)return;let t=e.target;if((t instanceof HTMLInputElement?e.key===`PageUp`||e.key===`PageDown`:_n.has(e.key)&&!(e.key===` `&&t instanceof HTMLButtonElement))&&e.preventDefault(),t===e.currentTarget){e.key.startsWith(`Arrow`)&&P&&!w&&le(0);return}if(!(t instanceof HTMLElement)||t.dataset.index===void 0)return;let n=Number(t.dataset.index),r=M.length-1,i=getComputedStyle(e.currentTarget).direction===`rtl`?-1:1,a;switch(e.key){case`ArrowDown`:a=n+dn,a>r&&(a=Math.floor(n/dn)<Math.floor(r/dn)?r:n);break;case`ArrowUp`:a=n-dn;break;case`ArrowRight`:a=Math.min(r,Math.max(0,n+i));break;case`ArrowLeft`:a=Math.min(r,Math.max(0,n-i));break;case`Home`:a=0;break;case`End`:a=r;break;default:return}a>=0&&le(a)},pe=e=>{let t=getComputedStyle(e.currentTarget).direction===`rtl`?-1:1,n=m.findIndex(e=>e.id===_.id),r;switch(e.key){case`ArrowRight`:r=n+t;break;case`ArrowLeft`:r=n-t;break;case`Home`:r=0;break;case`End`:r=m.length-1;break;default:return}e.preventDefault(),r=(r+m.length)%m.length;let i=e.currentTarget.querySelectorAll(`[role="tab"]`)[r],a=m[r];i&&a&&(ue(a,i),i.focus())},me=`Showing ${N+1}–${N+M.length} of ${O}${C?.more?`+`:``}`,H,he;return T?(H=`Images couldn't load`,he=(0,K.jsx)(On,{icon:qe,title:H,children:(0,K.jsx)(`button`,{type:`button`,className:`emdash-inline-ui-picker-action`,onClick:de,children:`Try again`})})):ee?(H=`Loading images`,he=(0,K.jsx)(`div`,{"aria-hidden":`true`,className:`emdash-inline-ui-picker-grid`,children:Array.from({length:q},(e,t)=>(0,K.jsx)(`span`,{className:`emdash-inline-ui-picker-tile`},t))})):O===0?(H=`No images yet`,he=v?(0,K.jsx)(On,{icon:Be,title:H,detail:`Images added to the media library show up here.`,children:(0,K.jsxs)(`a`,{href:un,target:`_blank`,rel:`noopener noreferrer`,className:`emdash-inline-ui-picker-action`,children:[`Open media library`,(0,K.jsx)(He,{"aria-hidden":`true`}),(0,K.jsx)(`span`,{className:`emdash-inline-ui-sr-only`,children:` (opens in a new tab)`})]})}):(0,K.jsx)(On,{icon:Be,title:H,detail:`Images added to ${_.name} show up here.`})):(H=me,he=(0,K.jsxs)(`div`,{id:p,role:`listbox`,"aria-label":`Images`,"aria-busy":w||void 0,className:`emdash-inline-ui-picker-grid`,children:[M.map((e,t)=>{let n=e.name||`Image`,r=a?.mediaId===e.id&&a.provider===e.chosen.provider;return(0,K.jsxs)(`button`,{type:`button`,role:`option`,"aria-selected":t===I,"aria-label":r?`${n} (current image)`:n,tabIndex:t===Math.max(I,0)?0:-1,"data-index":t,"data-highlighted":t===I?``:void 0,className:`emdash-inline-ui-picker-tile`,onPointerMove:e=>{if(t===I)return;let n=document.activeElement;n instanceof HTMLElement&&n.dataset.index!==void 0?e.currentTarget.focus({preventScroll:!0}):re(t)},onFocus:()=>{t!==I&&re(t)},onPointerDown:()=>{d.current=e.id},onClick:t=>{let n=d.current;d.current=null,t.detail>0&&n!==null&&n!==e.id||s(e.chosen)},children:[e.thumbnail&&(0,K.jsx)(`img`,{src:e.thumbnail,alt:``,loading:`lazy`,decoding:`async`,draggable:!1,onError:t=>Sn(t.currentTarget,e.original)},e.id),r&&(0,K.jsx)(`span`,{className:`emdash-inline-ui-picker-badge`,children:(0,K.jsx)(Je,{weight:`bold`,"aria-hidden":`true`})})]},t)}),k>1&&Array.from({length:q-M.length},(e,t)=>(0,K.jsx)(`span`,{"aria-hidden":`true`,className:`emdash-inline-ui-picker-filler`},`filler-${t}`))]})),(0,K.jsx)(kt,{root:e,children:(0,K.jsxs)(`div`,{ref:e=>{l.current=e,ae.setFloating(e)},role:`dialog`,"aria-label":i,tabIndex:-1,className:`emdash-inline-ui-picker`,style:{...z,..._t(B.transformOrigin),visibility:oe?void 0:`hidden`},...o?{[wt]:``}:{},onKeyDown:fe,onMouseDown:e=>{e.target instanceof HTMLInputElement||e.preventDefault()},onBlur:ce,children:[(0,K.jsx)(`span`,{className:`emdash-inline-ui-sr-only`,role:`status`,children:H}),m.length>1&&(0,K.jsx)(`div`,{role:`tablist`,"aria-label":`Image source`,className:`emdash-inline-ui-picker-tabs`,onKeyDown:pe,children:m.map(e=>(0,K.jsx)(`button`,{type:`button`,role:`tab`,"aria-selected":e.id===_.id,"aria-controls":P?p:void 0,tabIndex:e.id===_.id?0:-1,className:`emdash-inline-ui-picker-tab`,onClick:t=>ue(e,t.currentTarget),children:e.name},e.id))}),he,P&&(0,K.jsxs)(`div`,{className:`emdash-inline-ui-picker-foot`,children:[(0,K.jsx)(`span`,{className:`emdash-inline-ui-picker-count`,"aria-hidden":`true`,children:me}),(0,K.jsxs)(`nav`,{className:`emdash-inline-ui-pagination`,"aria-label":`Image pages`,children:[(0,K.jsx)(`button`,{type:`button`,"aria-label":`First page`,disabled:A<=1,onClick:()=>V(1),children:(0,K.jsx)(_e,{"aria-hidden":`true`})}),(0,K.jsx)(`button`,{type:`button`,"aria-label":`Previous page`,disabled:A<=1,onClick:()=>V(A-1),children:(0,K.jsx)(Ke,{"aria-hidden":`true`})}),(0,K.jsx)(`input`,{"aria-label":`Page number`,inputMode:`numeric`,autoComplete:`off`,value:L??String(A),onChange:e=>ie(e.target.value),onKeyDown:e=>{e.key!==`Enter`||e.nativeEvent.isComposing||(e.preventDefault(),L!==null&&V(Number(L)))},onBlur:()=>{L!==null&&V(Number(L))}}),(0,K.jsx)(`button`,{type:`button`,"aria-label":`Next page`,disabled:A>=k,onClick:()=>V(A+1),children:(0,K.jsx)(at,{"aria-hidden":`true`})}),(0,K.jsx)(`button`,{type:`button`,"aria-label":`Last page`,disabled:A>=k,onClick:()=>V(k),children:(0,K.jsx)(Fe,{"aria-hidden":`true`})})]})]})]})})}var An=`
	.emdash-inline-ui-picker {
		display: flex;
		width: 360px;
		max-width: calc(100vw - 16px);
		flex-direction: column;
		overflow: hidden;
		border-radius: 10px;
		background: var(--emdash-ui-surface);
		box-shadow: 0 0 0 1px var(--emdash-ui-line), var(--emdash-ui-shadow);
		outline: none;
		animation: emdash-inline-ui-menu-in 100ms cubic-bezier(0, 0, 0.2, 1);
	}
	.emdash-inline-ui-picker-tabs {
		display: flex;
		flex: none;
		gap: 2px;
		padding: 4px;
		overflow-x: auto;
		overscroll-behavior-x: contain;
		border-block-end: 1px solid var(--emdash-ui-hairline);
		scrollbar-width: none;
	}
	.emdash-inline-ui-picker-tab {
		flex: none;
		height: 28px;
		padding: 0 10px;
		border: 0;
		border-radius: 6px;
		background: transparent;
		color: var(--emdash-ui-subtle);
		cursor: pointer;
		font-size: 13px;
		outline: none;
	}
	.emdash-inline-ui-picker-tab:hover {
		color: var(--emdash-ui-text);
	}
	.emdash-inline-ui-picker-tab[aria-selected="true"] {
		background: var(--emdash-ui-tint);
		color: var(--emdash-ui-text);
		font-weight: 500;
	}
	.emdash-inline-ui-picker-tab:focus-visible {
		box-shadow: 0 0 0 2px var(--emdash-ui-brand);
	}
	/* Rows keep their tiles' height and the grid scrolls, rather than squeezing them. */
	.emdash-inline-ui-picker-grid {
		display: grid;
		min-height: 0;
		flex: 0 1 auto;
		grid-template-columns: repeat(${dn}, minmax(0, 1fr));
		grid-auto-rows: max-content;
		gap: 4px;
		padding: 4px;
		overflow-y: auto;
		overscroll-behavior: contain;
		scroll-padding-block: 4px;
	}
	.emdash-inline-ui-picker-tile {
		position: relative;
		aspect-ratio: 1;
		padding: 0;
		overflow: hidden;
		border: 0;
		border-radius: 6px;
		background: var(--emdash-ui-tint);
		cursor: pointer;
		outline: none;
	}
	.emdash-inline-ui-picker-tile img {
		display: block;
		width: 100%;
		height: 100%;
		object-fit: cover;
	}
	.emdash-inline-ui-picker-tile::after {
		content: "";
		position: absolute;
		inset: 0;
		border-radius: inherit;
		box-shadow: inset 0 0 0 1px light-dark(rgb(0 0 0 / 0.06), rgb(255 255 255 / 0.07));
		pointer-events: none;
	}
	.emdash-inline-ui-picker-tile[data-highlighted]::after {
		box-shadow: inset 0 0 0 2px var(--emdash-ui-brand), inset 0 0 0 4px var(--emdash-ui-surface);
	}
	.emdash-inline-ui-picker-filler {
		aspect-ratio: 1;
		visibility: hidden;
	}
	.emdash-inline-ui-picker-badge {
		position: absolute;
		inset-block-start: 6px;
		inset-inline-end: 6px;
		display: grid;
		width: 20px;
		height: 20px;
		place-items: center;
		border-radius: 999px;
		background: var(--emdash-ui-brand);
		box-shadow: 0 0 0 2px var(--emdash-ui-surface);
		color: #fff;
	}
	.emdash-inline-ui-picker-badge svg {
		width: 12px;
		height: 12px;
	}
	.emdash-inline-ui-picker-message {
		display: flex;
		flex-direction: column;
		align-items: center;
		gap: 2px;
		padding: 28px 16px;
		color: var(--emdash-ui-subtle);
		text-align: center;
	}
	.emdash-inline-ui-picker-message > svg {
		width: 28px;
		height: 28px;
		margin-block-end: 6px;
	}
	.emdash-inline-ui-picker-message strong {
		max-width: 100%;
		color: var(--emdash-ui-text);
		font-weight: 500;
		overflow-wrap: anywhere;
	}
	.emdash-inline-ui-picker-action {
		display: inline-flex;
		height: 32px;
		align-items: center;
		gap: 6px;
		margin-block-start: 12px;
		padding: 0 10px;
		border: 0;
		border-radius: 6px;
		background: transparent;
		box-shadow: 0 0 0 1px var(--emdash-ui-line);
		color: var(--emdash-ui-text);
		cursor: pointer;
		outline: none;
	}
	.emdash-inline-ui-picker-action:hover {
		background: var(--emdash-ui-tint);
	}
	.emdash-inline-ui-picker-action:focus-visible {
		box-shadow: 0 0 0 2px var(--emdash-ui-brand);
	}
	.emdash-inline-ui-picker-action > svg {
		width: 14px;
		height: 14px;
		color: var(--emdash-ui-subtle);
	}
	.emdash-inline-ui-picker-foot {
		display: flex;
		flex: none;
		align-items: center;
		gap: 12px;
		padding-block: 6px;
		padding-inline: 12px 6px;
		border-block-start: 1px solid var(--emdash-ui-hairline);
		color: var(--emdash-ui-subtle);
		font-size: 12px;
		line-height: 16px;
	}
	.emdash-inline-ui-picker-count {
		min-width: 0;
		flex: 1;
		overflow: hidden;
		font-variant-numeric: tabular-nums;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.emdash-inline-ui-pagination {
		display: flex;
		flex: none;
		overflow: hidden;
		border-radius: 8px;
		box-shadow: 0 0 0 1px var(--emdash-ui-line);
	}
	.emdash-inline-ui-pagination > button,
	.emdash-inline-ui-pagination > input {
		width: 28px;
		height: 28px;
		padding: 0;
		border: 0;
		background: var(--emdash-ui-surface);
		color: var(--emdash-ui-text);
		outline: none;
	}
	.emdash-inline-ui-pagination > :not(:first-child) {
		border-inline-start: 1px solid var(--emdash-ui-line);
	}
	.emdash-inline-ui-pagination > button {
		display: grid;
		place-items: center;
		cursor: pointer;
	}
	.emdash-inline-ui-pagination > button:hover:not(:disabled) {
		background: var(--emdash-ui-tint);
	}
	.emdash-inline-ui-pagination > button:disabled {
		color: var(--emdash-ui-placeholder);
		cursor: default;
	}
	.emdash-inline-ui-pagination > :focus-visible {
		box-shadow: inset 0 0 0 2px var(--emdash-ui-brand);
	}
	.emdash-inline-ui-pagination svg {
		width: 14px;
		height: 14px;
	}
	.emdash-inline-ui-pagination:dir(rtl) svg {
		scale: -1 1;
	}
	.emdash-inline-ui-pagination > input {
		width: 36px;
		font-size: 12px;
		font-variant-numeric: tabular-nums;
		text-align: center;
	}
	@media (pointer: coarse) {
		.emdash-inline-ui-pagination > button,
		.emdash-inline-ui-pagination > input {
			width: 40px;
			height: 40px;
		}
		/* iOS zooms the page into a field with smaller text. */
		.emdash-inline-ui-pagination > input {
			font-size: 16px;
		}
		.emdash-inline-ui-picker-tab,
		.emdash-inline-ui-picker-action {
			height: 44px;
		}
	}
	@media (prefers-reduced-motion: reduce) {
		.emdash-inline-ui-picker {
			animation: none;
		}
	}
`,jn=`emdashInlineImageToolbar`,Mn=`button:not([disabled]), a[href], input`,Nn=100,Pn=`Add a caption`;function Fn(e){return e===`left`||e===`center`||e===`right`||e===`wide`||e===`full`?e:void 0}function X(e){return typeof e==`number`&&Number.isFinite(e)&&e>0?e:void 0}function In(e){let t=X(e.width),n=X(e.height),r=X(e.displayWidth),i=X(e.displayHeight),a=t&&n?t/n:void 0;return r&&i?{width:r,height:i}:r&&a?{width:r,height:Math.round(r/a)}:i&&a?{width:Math.round(i*a),height:i}:{width:t,height:n}}function Ln(e){let{selection:t}=e;return t instanceof j&&t.node.type.name===`image`?t:null}function Rn(e,t){let n=e.view.nodeDOM(t);return n instanceof HTMLElement?n.querySelector(`figcaption textarea`):null}function zn(e){e.view.dispatch(e.state.tr.setMeta(`focus`,{event:void 0}).setMeta(`addToHistory`,!1))}function Bn(e,t,n){e.commands.command(({tr:e,state:r})=>{let i=r.schema.nodes.image;if(!i)return!1;let a=e.doc.resolve(Math.min(t,e.doc.content.size)),o=i.create(n),s=a.parent.isTextblock&&a.parent.childCount===0,c=a.depth;for(;c>1&&a.node(c-1).childCount===1;)c--;let l;if(a.depth===0)l=a.pos,e.insert(l,o);else if(s&&c===1)l=a.before(1),e.replaceWith(l,a.after(1),o);else if(a.depth===1&&a.parentOffset===0)l=a.before(1),e.insert(l,o);else{let t=a.after(1);s&&e.deleteRange(a.before(),a.after()),l=e.mapping.map(t),e.insert(l,o)}return e.setSelection(j.create(e.doc,l)).scrollIntoView(),!0})}function Vn(e,t){let n=X(e.width),r=X(e.height),i=X(t.width),a=X(t.height);return!n||!r||!i||!a?!1:Math.abs(n*a-r*i)<=Math.max(i,a)}function Hn(e,t,n){e.commands.command(({tr:e})=>{let r=e.doc.nodeAt(t);if(r?.type.name!==`image`)return!1;let i=r.attrs,a={width:i.displayWidth,height:i.displayHeight},o=Vn(a,i)&&!Vn(a,n);return e.setNodeMarkup(t,void 0,{...i,...n,title:null,...o?{displayHeight:null}:{}}),e.setSelection(j.create(e.doc,t)),!0})}function Un(e,t){if(e.pointerType!==`mouse`)return;let n=e.currentTarget.closest(`[draggable]`);n&&(n.draggable=t)}function Wn(e){e.dataTransfer.types.includes(`Files`)&&e.preventDefault()}function Gn({node:e,editor:t,getPos:n,updateAttributes:r}){let i=e.attrs,a=typeof i.src==`string`?i.src:``,o=typeof i.alt==`string`?i.alt:``,s=typeof i.title==`string`&&i.title?i.title:void 0,c=typeof i.caption==`string`?i.caption:``,l=Fn(i.alignment),{width:u,height:d}=In(i),f=G.useRef(null);G.useEffect(()=>{let e=f.current;if(!e)return;let t=e=>{e.dataTransfer?.types.includes(`Files`)||e.stopPropagation()};return e.addEventListener(`dragover`,t),e.addEventListener(`drop`,t),()=>{e.removeEventListener(`dragover`,t),e.removeEventListener(`drop`,t)}},[]);let p=()=>{let e=n();typeof e==`number`&&t.commands.setNodeSelection(e)},m=e=>{e.target instanceof Element&&e.target.closest(`figcaption`)||(p(),t.view.focus())};return(0,K.jsxs)(w,{as:`figure`,className:l?`emdash-image emdash-image--align-${l}`:`emdash-image`,onPointerDown:e=>{e.pointerType===`mouse`&&e.isPrimary&&e.button===0&&m(e)},onClick:m,onDragEnter:Wn,onDragOver:Wn,children:[(0,K.jsx)(`img`,{src:a,alt:o,title:s,width:u,height:d,draggable:!1,"data-drag-handle":``}),(0,K.jsx)(`figcaption`,{"data-value":c||Pn,children:(0,K.jsx)(`textarea`,{ref:f,rows:1,tabIndex:-1,dir:`auto`,value:c,placeholder:Pn,"aria-label":`Caption`,onChange:e=>r({caption:e.target.value}),onFocus:()=>{p(),zn(t)},onKeyDown:r=>{if(r.nativeEvent.isComposing||r.keyCode===229)return;let i=n();if(typeof i==`number`){if(r.key===`Enter`){r.preventDefault();let n=i+e.nodeSize;t.chain().insertContentAt(n,{type:`paragraph`}).focus(n+1).run()}else(r.key===`Escape`||r.key===`Tab`&&r.shiftKey)&&(r.preventDefault(),t.commands.setNodeSelection(i),t.view.focus())}},onPointerEnter:e=>Un(e,!1),onPointerLeave:e=>Un(e,!0)})})]})}var Kn=n.extend({addAttributes(){return{...this.parent?.(),alignment:{default:null,rendered:!1},link:{default:null,rendered:!1}}},addNodeView(){return ee(Gn)},addKeyboardShortcuts(){return{Tab:({editor:e})=>{let t=Ln(e.state),n=t&&Rn(e,t.from);return n?(n.focus(),!0):!1}}}});function qn({value:e,onChange:t,onSave:n,onCancel:r}){let i=G.useRef(null);return G.useEffect(()=>{i.current?.focus(),i.current?.select()},[]),(0,K.jsxs)(`div`,{className:`emdash-inline-ui-field-row`,children:[(0,K.jsx)(`input`,{ref:i,type:`text`,dir:`auto`,autoComplete:`off`,className:`emdash-inline-ui-input`,value:e,placeholder:`Describe the image`,"aria-label":`Alt text`,onChange:e=>t(e.target.value),onKeyDown:e=>{e.nativeEvent.isComposing||e.keyCode===229||(e.key===`Enter`?(e.preventDefault(),n()):e.key===`Escape`&&(e.preventDefault(),r()))}}),(0,K.jsx)(U,{label:`Cancel`,onClick:r,children:(0,K.jsx)(Ge,{})}),(0,K.jsx)(U,{label:`Save alt text`,onClick:n,children:(0,K.jsx)(Je,{})})]})}function Jn({editor:e,uiRoot:t,scrollTarget:n,onReplaced:r}){let[i,a]=G.useState(`controls`),[o,s]=G.useState(!1),[c,l]=G.useState(!1),[u,d]=G.useState(``),f=G.useRef(null),p=G.useRef(null),m=G.useRef(null),h=G.useRef(-1/0),g=T({editor:e,selector:({editor:e})=>{let t=Ln(e.state),n=t?.node.attrs;return{position:t?.from??null,alt:typeof n?.alt==`string`?n.alt:``,mediaId:typeof n?.mediaId==`string`?n.mediaId:``,provider:typeof n?.provider==`string`&&n.provider?n.provider:`local`}}}),_=g.alt.trim()!==``;G.useEffect(()=>{a(`controls`),s(!1)},[g.position]),G.useEffect(()=>{c&&!e.isDestroyed&&e.view.dispatch(e.state.tr.setMeta(jn,`updatePosition`))},[e,i,c]);let v=G.useCallback(()=>t,[t]),y=G.useMemo(()=>({strategy:`absolute`,placement:`top`,offset:10,flip:{padding:8},shift:{padding:8},size:{padding:8,apply:({availableWidth:e,elements:t})=>{t.floating.style.maxWidth=`${Math.max(0,e)}px`}},scrollTarget:n,onShow:()=>{l(!0),performance.now()-h.current>Nn&&Ct(p.current)},onHide:()=>{h.current=performance.now(),l(!1),a(`controls`),s(!1)}}),[n]),b=G.useCallback(({editor:e,element:n,state:r,view:i})=>{let a=Ln(r);if(!e.isEditable||!a)return!1;let o=n.ownerDocument.activeElement,s=i.hasFocus()||n.contains(o)||!!o?.closest(`[data-emdash-bubble-popup]`)||!!i.nodeDOM(a.from)?.contains(o);return s&&Dt(n,t),s},[t]),x=G.useMemo(()=>({getBoundingClientRect:()=>f.current?.getBoundingClientRect()??new DOMRect,get contextElement(){return f.current??void 0}}),[]),C=G.useCallback(()=>m.current?.getBoundingClientRect()??new DOMRect,[]),w=()=>{m.current?.focus({preventScroll:!0}),s(!1)},E=t=>{t.mediaId===g.mediaId&&t.provider===g.provider?w():(g.position!==null&&Hn(e,g.position,t),w(),r())},D=()=>{let e=document.activeElement;(f.current?.contains(e)||e?.closest(`[data-emdash-bubble-popup]`))&&p.current?.focus({preventScroll:!0}),s(!1),d(g.alt),a(`alt`)},O=()=>{e.view.focus(),a(`controls`)};return(0,K.jsxs)(K.Fragment,{children:[(0,K.jsx)(S,{ref:f,editor:e,pluginKey:jn,appendTo:v,updateDelay:0,options:y,shouldShow:b,children:(0,K.jsx)(`div`,{ref:p,tabIndex:-1,role:`toolbar`,"aria-label":`Image controls`,className:`emdash-inline-ui-bar emdash-image-bubble-menu`,onMouseDown:()=>{e.view.hasFocus()||e.view.dispatch(e.state.tr.setMeta(`blur`,{event:{relatedTarget:p.current}}))},onKeyDown:t=>{if(t.key===`Tab`&&t.shiftKey&&g.position!==null){let n=Rn(e,g.position),r=t.currentTarget.querySelector(Mn);if(n&&document.activeElement===r){t.preventDefault(),n.focus();return}}gt(t,e)},children:(0,K.jsx)(Tt.Provider,{value:c,children:(0,K.jsx)(bt,{children:i===`alt`?(0,K.jsx)(qn,{value:u,onChange:d,onSave:()=>{let t=u.trim();t!==g.alt.trim()&&e.commands.updateAttributes(`image`,{alt:t||null}),O()},onCancel:O}):(0,K.jsxs)(K.Fragment,{children:[(0,K.jsx)(ht,{label:`Replace`,icon:(0,K.jsx)(Ue,{"aria-hidden":`true`}),expanded:o,buttonRef:m,onClick:()=>o?w():s(!0)}),(0,K.jsx)(ht,{label:`Alt text`,icon:(0,K.jsx)(Ie,{"aria-hidden":`true`}),pressed:_,tooltip:_?g.alt.trim():`No description yet`,onClick:D}),(0,K.jsx)(W,{}),(0,K.jsx)(U,{label:`Delete image`,onClick:()=>{e.view.focus(),e.commands.deleteSelection()},children:(0,K.jsx)(pe,{})})]})})})})}),o&&g.position!==null&&(0,K.jsx)(kn,{uiRoot:t,reference:x,origin:C,gap:4,label:`Replace image`,current:{provider:g.provider,mediaId:g.mediaId},fromToolbar:!0,onChoose:E,onClose:e=>e===`blur`?s(!1):w()})]})}var Yn=`
	.emdash-inline-editor .emdash-image {
		margin: 1.5rem 0;
	}
	.emdash-inline-editor .emdash-image img {
		max-width: 100%;
		height: auto;
	}
	.emdash-inline-editor .ProseMirror-selectednode > .emdash-image > img {
		outline: 2px solid oklch(57.72% 0.2324 260);
		outline-offset: 3px;
	}
	.emdash-inline-editor .emdash-image figcaption {
		display: grid;
		margin-top: 0.5rem;
		color: var(--emdash-caption-color, var(--color-muted, #666));
		font-size: 0.875rem;
		text-align: center;
	}
	/* An invisible copy of the text sizes the cell the field fills, so the field grows as it wraps. */
	.emdash-inline-editor .emdash-image figcaption::after,
	.emdash-inline-editor .emdash-image figcaption textarea {
		grid-area: 1 / 1;
		min-width: 0;
		margin: 0;
		padding: 0;
		border: 0;
		font: inherit;
		letter-spacing: inherit;
		line-height: inherit;
		text-align: inherit;
		white-space: pre-wrap;
		overflow-wrap: anywhere;
	}
	.emdash-inline-editor .emdash-image figcaption::after {
		content: attr(data-value) " ";
		visibility: hidden;
	}
	.emdash-inline-editor .emdash-image figcaption textarea {
		display: block;
		width: 100%;
		height: 100%;
		overflow: hidden;
		resize: none;
		background: transparent;
		color: inherit;
		outline: none;
	}
	.emdash-inline-editor .emdash-image figcaption textarea::placeholder {
		color: inherit;
		opacity: 0.6;
	}
	.emdash-inline-editor .emdash-image figcaption textarea:focus-visible {
		border-radius: 2px;
		outline: 2px solid color-mix(in srgb, currentColor 35%, transparent);
		outline-offset: 2px;
	}
	.emdash-inline-editor .emdash-image--align-left,
	.emdash-inline-editor .emdash-image--align-right {
		width: fit-content;
		max-width: 50%;
	}
	.emdash-inline-editor .emdash-image--align-left {
		float: left;
		margin: 0 1.5rem 1rem 0;
	}
	.emdash-inline-editor .emdash-image--align-right {
		float: right;
		margin: 0 0 1rem 1.5rem;
	}
	.emdash-inline-editor .emdash-image--align-center {
		width: fit-content;
		margin-inline: auto;
	}
	.emdash-inline-editor .emdash-image--align-wide,
	.emdash-inline-editor .emdash-image--align-full {
		width: 100%;
	}
	@media (max-width: 640px) {
		.emdash-inline-editor .emdash-image--align-left,
		.emdash-inline-editor .emdash-image--align-right {
			float: none;
			width: 100%;
			max-width: 100%;
			margin-inline: 0;
		}
	}
`,Xn=`emdashInlineTextToolbar`,Zn=`emdashInlineLinkToolbar`,Qn=/auto|scroll|overlay/;function $n(e){for(let t=e.parentElement;t&&t!==document.body;t=t.parentElement){let e=getComputedStyle(t);if(Qn.test(e.overflowY+e.overflowX))return t}}function er(e){let[t,n]=G.useState(null);return G.useEffect(()=>n($n(e.view.dom)),[e]),t}var tr=[{mark:`bold`,label:`Bold`,icon:ot},{mark:`italic`,label:`Italic`,icon:Qe},{mark:`underline`,label:`Underline`,icon:ve},{mark:`strike`,label:`Strikethrough`,icon:de},{mark:`code`,label:`Inline Code`,icon:ze}],nr=[`bold`,`italic`,`underline`,`strike`,`code`,`subscript`,`superscript`],rr=[{value:`left`,label:`Left`,icon:Le},{value:`center`,label:`Center`,icon:xe},{value:`right`,label:`Right`,icon:fe}],ir=/\S/,ar=/^(?:https?:|mailto:|tel:|\/|#)/i,or=/^https?:\/\/(?:www\.)?/i,sr=/^([a-z][a-z0-9+.-]*:|[/#?])/i,cr=/^\S+\.\S{2,}$/,lr=/^[^\s@/:]+@[^\s@/]+\.[^\s@/]{2,}$/,ur=/^(?:localhost|[a-z0-9-]+(?:\.[a-z0-9-]+)+):\d+(?:[/?#]|$)/i,dr=/^(?:\.{1,2}\/|[^./]+\/)/;function fr(e){let t=e.trim();return ur.test(t)?`https://${t}`:sr.test(t)||dr.test(t)?t:lr.test(t)?`mailto:${t}`:cr.test(t)?`https://${t}`:t}function Z(e){let t=e.schema.marks.link;if(!t)return;let{$from:n,empty:r}=e.selection,i=t.isInSet(n.nodeAfter?.marks??[]);return r?i??t.isInSet(n.nodeBefore?.marks??[]):i}function pr(e,t){let n=fr(t);if(!e.can().setLink({href:n}))return!1;let r=e.chain().focus().extendMarkRange(`link`,Z(e.state)?.attrs).setLink({href:n});return e.state.selection.empty&&!e.isActive(`link`)?r.run():r.command(({tr:e,state:t})=>{let n=t.schema.marks.link;return n?(e.setSelection(s.near(e.doc.resolve(e.selection.to),-1)),e.removeStoredMark(n),!0):!1}).run()}function mr(e){e.chain().focus().extendMarkRange(`link`,Z(e.state)?.attrs).unsetLink().run()}function hr(e){if(e.isDestroyed||!e.view.dom.isConnected)return null;let{state:t,view:n}=e,r=Z(t),i=r&&k(t.selection.$from,r.type,r.attrs);if(!i)return null;let a=n.domAtPos(i.from),o=n.domAtPos(i.to),s=document.createRange();s.setStart(a.node,a.offset),s.setEnd(o.node,o.offset);let c=n.coordsAtPos(t.selection.from),l=(c.top+c.bottom)/2,u=[...s.getClientRects()].filter(e=>e.width>0&&e.top<=l&&e.bottom>=l);if(u.length===0)return null;let d=Math.min(...u.map(e=>e.left)),f=Math.min(...u.map(e=>e.top)),p=Math.max(...u.map(e=>e.right)),m=Math.max(...u.map(e=>e.bottom));return new DOMRect(d,f,p-d,m-f)}function gr(e){let t=getComputedStyle(e.view.dom).direction===`rtl`?`right`:`left`,n=new Set,r=!1,{from:i,to:a}=e.state.selection;e.state.doc.nodesBetween(i,a,(e,i,a)=>{if(e.type.name!==`paragraph`&&e.type.name!==`heading`)return!0;a?.type.name!==`doc`&&(r=!0);let o=e.attrs.textAlign;return n.add(o===`left`||o===`center`||o===`right`||o===`justify`?o:t),!1});let o=r||n.size===0;return{value:!o&&n.size===1?[...n][0]:void 0,unavailable:o}}function _r({editor:e,appendTo:t,scrollTarget:n,onEdit:r}){let i=T({editor:e,selector:({editor:e})=>{let t=Z(e.state)?.attrs.href;return typeof t==`string`?t:``}}),[a,o]=G.useState(!1),c=G.useRef(null),l=G.useRef(null),u=G.useCallback(()=>{let t=hr(e);return t&&{getBoundingClientRect:()=>t,getClientRects:()=>[t]}},[e]);G.useLayoutEffect(()=>{a&&!e.isDestroyed&&e.view.dispatch(e.state.tr.setMeta(Zn,`updatePosition`))},[e,i,a]);let d=G.useMemo(()=>({strategy:`absolute`,placement:`bottom-start`,offset:6,flip:{padding:8},shift:{padding:8},scrollTarget:n,onShow:()=>{o(!0),Ct(l.current)},onHide:()=>o(!1)}),[n]),f=G.useCallback(({editor:e,element:n,state:r,oldState:i,view:a})=>{let o=e.isEditable&&r.selection instanceof s&&r.selection.empty&&Z(r)!==void 0&&(e.isActive(`link`)||!i||i.doc.eq(r.doc))&&(a.hasFocus()||n.contains(n.ownerDocument.activeElement));return o&&Dt(n,t()),o},[t]);return(0,K.jsx)(S,{ref:c,editor:e,pluginKey:Zn,appendTo:t,getReferencedVirtualElement:u,updateDelay:0,options:d,shouldShow:f,children:(0,K.jsx)(`div`,{ref:l,role:`toolbar`,"aria-label":`Link options`,className:`emdash-inline-ui-bar emdash-inline-ui-link-preview emdash-link-bubble-menu`,onKeyDown:t=>gt(t,e),children:(0,K.jsx)(Tt.Provider,{value:a,children:(0,K.jsxs)(bt,{children:[(0,K.jsx)(nt,{className:`emdash-inline-ui-link-globe`,"aria-hidden":`true`}),ar.test(i)?(0,K.jsx)(`a`,{href:i,target:`_blank`,rel:`noopener noreferrer`,dir:`auto`,className:`emdash-inline-ui-link-url`,children:i.replace(or,``)}):(0,K.jsx)(`span`,{dir:`auto`,className:`emdash-inline-ui-link-url`,children:i}),(0,K.jsx)(W,{}),(0,K.jsx)(U,{label:`Edit link`,onClick:r,children:(0,K.jsx)(Pe,{})}),(0,K.jsx)(U,{label:`Remove link`,onClick:()=>mr(e),children:(0,K.jsx)(Re,{})})]})})})})}function vr({editor:e,linked:t,onDone:n}){let[r,i]=G.useState(()=>{let t=e.getAttributes(`link`).href;return typeof t==`string`?t:``}),[a,o]=G.useState(!1),s=G.useRef(null),c=G.useId();G.useEffect(()=>{s.current?.focus()},[]),G.useEffect(()=>{e.isDestroyed||e.view.dispatch(e.state.tr.setMeta(Xn,`updatePosition`))},[e,a]);let l=()=>{mr(e),n()},u=()=>{r.trim()===``?l():pr(e,r)?n():o(!0)};return(0,K.jsxs)(`div`,{className:`emdash-inline-ui-link-edit`,children:[(0,K.jsxs)(`div`,{className:`emdash-inline-ui-field`,children:[(0,K.jsx)(`input`,{ref:s,type:`text`,inputMode:`url`,autoComplete:`off`,spellCheck:!1,className:`emdash-inline-ui-input`,value:r,placeholder:`Type or paste a URL`,"aria-label":`Link URL`,"aria-invalid":a||void 0,"aria-describedby":a?c:void 0,onChange:e=>{i(e.target.value),o(!1)},onKeyDown:t=>{t.nativeEvent.isComposing||(t.key===`Enter`?(t.preventDefault(),u()):t.key===`Escape`&&(t.preventDefault(),n(),e.commands.focus()))}}),a&&(0,K.jsx)(`p`,{id:c,role:`alert`,className:`emdash-inline-ui-field-error`,children:`This link can't be used. Enter a web address, such as https://example.com.`})]}),(0,K.jsx)(U,{label:`Apply link`,onClick:u,children:(0,K.jsx)(Je,{})}),t&&(0,K.jsx)(U,{label:`Remove link`,onClick:l,children:(0,K.jsx)(Re,{})})]})}var yr={unavailable:!0};function br({editor:e,uiRoot:t,onImageReplaced:n,comment:r}){let[i,a]=G.useState(!1),[o,c]=G.useState(null),l=(e,t)=>c(n=>t?e:n===e?null:n),[u,d]=G.useState(!1),f=G.useRef(null),p=G.useRef(null),m=G.useRef(i);m.current=i,vt(e,t);let h=er(e),g=T({editor:e,selector:({editor:e})=>({bold:e.isActive(`bold`),italic:e.isActive(`italic`),underline:e.isActive(`underline`),strike:e.isActive(`strike`),code:e.isActive(`code`),subscript:e.isActive(`subscript`),superscript:e.isActive(`superscript`),link:e.isActive(`link`),canTurnInto:en(e),blockType:$t(e)})}),_=G.useCallback(()=>t,[t]),v=G.useMemo(()=>({strategy:`absolute`,placement:`top-start`,offset:8,flip:{padding:8},shift:{padding:8},size:{padding:8,apply:({availableWidth:e,elements:t})=>{t.floating.style.maxWidth=`${Math.max(0,e)}px`}},scrollTarget:h??void 0,onShow:()=>{let e=p.current;d(!0),Ct(e),m.current&&e?.querySelector(`input`)?.focus()},onHide:()=>{d(!1),a(!1),c(null)}}),[h]),y=G.useCallback(({editor:e,element:n,state:r,view:i})=>{let{selection:a}=r,o=n.ownerDocument.activeElement,c=n.contains(o)||!!o?.closest(`[data-emdash-bubble-popup]`),l=e.isEditable&&(a instanceof s||a instanceof N)&&ir.test(r.doc.textBetween(a.from,a.to,` `))&&!e.isActive(`codeBlock`)&&(i.hasFocus()||c);return l&&Dt(n,t),l},[t]),b=Yt.find(e=>e.id===g.blockType),x=[{label:`Turn into`,items:Xt(g.blockType).map(t=>({label:t.label,icon:t.icon,role:`menuitemradio`,checked:t.id===g.blockType,onSelect:()=>cn(e,t.id)}))}],C=o===`more`?gr(e):yr,w=[{items:[{label:`Subscript`,icon:$e,role:`menuitemcheckbox`,checked:g.subscript,onSelect:()=>e.chain().focus().toggleSubscript().run()},{label:`Superscript`,icon:Ae,role:`menuitemcheckbox`,checked:g.superscript,onSelect:()=>e.chain().focus().toggleSuperscript().run()}]},{label:`Align`,items:rr.map(({value:t,label:n,icon:r})=>({label:n,icon:r,role:`menuitemradio`,checked:C.value===t,disabled:C.unavailable,onSelect:()=>e.chain().focus().setTextAlign(t).run()}))},{items:[{label:`Clear formatting`,icon:ke,onSelect:()=>{let t=e.chain().focus();for(let e of nr)t.unsetMark(e);t.run()}}]}];return h===null?null:(0,K.jsxs)(St.Provider,{value:t,children:[(0,K.jsx)(_r,{editor:e,appendTo:_,scrollTarget:h,onEdit:()=>{e.chain().focus().extendMarkRange(`link`,Z(e.state)?.attrs).run(),a(!0)}}),(0,K.jsx)(S,{ref:f,editor:e,pluginKey:Xn,appendTo:_,updateDelay:120,options:v,shouldShow:y,children:(0,K.jsx)(`div`,{ref:p,role:`toolbar`,"aria-label":`Format selection`,className:`emdash-inline-ui-bar emdash-bubble-menu`,onKeyDown:t=>gt(t,e),children:(0,K.jsx)(Tt.Provider,{value:u,children:(0,K.jsx)(bt,{children:i?(0,K.jsx)(vr,{editor:e,linked:g.link,onDone:()=>a(!1)}):(0,K.jsxs)(`div`,{className:`emdash-inline-ui-toolbar`,children:[g.canTurnInto&&(0,K.jsxs)(K.Fragment,{children:[(0,K.jsx)(mt,{editor:e,label:`Turn into`,placement:`bottom-start`,open:o===`turnInto`,onOpenChange:e=>l(`turnInto`,e),trigger:(0,K.jsxs)(K.Fragment,{children:[(0,K.jsx)(`span`,{className:`emdash-inline-ui-trigger-label`,children:b?.label??`Turn into`}),(0,K.jsx)(H,{className:`emdash-inline-ui-caret`,"aria-hidden":`true`})]}),groups:x}),(0,K.jsx)(W,{})]}),(0,K.jsx)(U,{label:g.link?`Edit link`:`Add link`,active:g.link,onClick:()=>a(!0),children:(0,K.jsx)(be,{})}),(0,K.jsx)(W,{}),tr.map(({mark:t,label:n,icon:r})=>(0,K.jsx)(U,{label:n,active:g[t],onClick:()=>e.chain().focus().toggleMark(t).run(),children:(0,K.jsx)(r,{})},t)),(0,K.jsx)(W,{}),(0,K.jsx)(mt,{editor:e,label:`More formatting`,placement:`bottom-end`,iconOnly:!0,open:o===`more`,onOpenChange:e=>l(`more`,e),trigger:(0,K.jsx)(st,{weight:`bold`,"aria-hidden":`true`}),groups:w}),r&&(0,K.jsxs)(K.Fragment,{children:[(0,K.jsx)(W,{}),(0,K.jsx)(U,{label:r.label,onClick:r.onClick,children:(0,K.jsx)(Ye,{})})]})]})})})})}),(0,K.jsx)(Jn,{editor:e,uiRoot:t,scrollTarget:h,onReplaced:n})]})}var Q={ready:`emdash:inline-editor-ready`,start:`emdash:editorial-comments-start`,threads:`emdash:editorial-threads`,open:`emdash:editorial-open`,closed:`emdash:editorial-closed`,anchorsChanged:`emdash:editorial-anchors-changed`},xr=100,Sr={"too-long":`selectionTooLong`,empty:`selectionOneParagraph`,"multiple-blocks":`selectionOneParagraph`,unsupported:`selectionUnsupported`,unkeyed:`selectionUnkeyed`};function Cr(e,t){return(e.type===`text`||e.type===`block`)&&e.field===t}function wr(e,t){let n=e.state.doc.content.size,r=e.view.coordsAtPos(Math.min(t.from,n),1),i=e.view.coordsAtPos(Math.min(t.to,n),-1);if(r.top>=i.bottom||i.top>=r.bottom)return new DOMRect(i.left,i.top,0,i.bottom-i.top);let a=Math.min(r.left,i.left),o=Math.min(r.top,i.top);return new DOMRect(a,o,Math.max(r.right,i.right)-a,Math.max(r.bottom,i.bottom)-o)}var Tr=[`commentOnSelection`,`selectionTooLong`,`selectionOneParagraph`,`selectionUnsupported`,`selectionUnkeyed`];function Er(e){return!e||typeof e!=`object`?!1:Tr.every(t=>typeof Reflect.get(e,t)==`string`)}function Dr(e){if(!(e instanceof CustomEvent))return null;let t=e.detail;return t&&typeof t==`object`?t:null}function Or(e){return Array.isArray(e)&&e.every(e=>e&&typeof e==`object`&&typeof e.id==`string`&&e.anchor&&typeof e.anchor==`object`)}function kr({editor:e,bridge:t,root:n,collection:r,entryId:i,field:a,beforeDraft:o}){let s=G.useRef([]),c=G.useRef(null),[u,d]=G.useState(null),[f,p]=G.useState(null),h=G.useCallback(e=>e?.collection===r&&e.id===i&&e.field===a,[r,i,a]),g=G.useCallback((t,n,o)=>{if(!e)return;let s={getBoundingClientRect:()=>wr(e,(`threadId`in t?x(e.state).find(e=>e.threadId===t.threadId):m(e.state))??n),contextElement:e.view.dom};document.dispatchEvent(new CustomEvent(Q.open,{detail:{collection:r,id:i,field:a,position:s,returnFocus:o?e.view.dom:null,...t}}))},[r,e,i,a]),_=G.useCallback((t,n)=>{if(!e||e.isDestroyed)return;let r=x(e.state),i=r.find(e=>e.threadId===t),a=i?r.filter(e=>e.kind===i.kind&&e.from===i.from&&e.to===i.to).map(e=>e.threadId):[t];B(e.state,e.view.dispatch,{activeThreadId:t,pending:null}),g({threadId:t,threadIds:a},i??e.state.selection,n)},[g,e]),v=G.useCallback(()=>{if(!e||e.isDestroyed||!u)return;let{selection:t}=e.state;if(t.empty){let n=t.from,r=null;for(let t of x(e.state))n<=t.from||n>=t.to||(!r||t.to-t.from<r.to-r.from)&&(r=t);if(r){p(null),_(r.threadId,!0);return}}let n=l(e.state,e.view.dispatch,a,L,e.isEditable);n.ok?(c.current=n.anchor,p(null),B(e.state,e.view.dispatch,{pending:n.range,activeThreadId:null}),o(),g({draft:{anchor:n.anchor}},n.range,!0)):p(u[Sr[n.reason]])},[o,g,e,a,u,_]),y=G.useCallback(()=>{if(!e||e.isDestroyed)return;let t=[];for(let n of s.current){if(n.status!==`open`||!Cr(n.anchor,a))continue;let r=D(e.state.doc,n.anchor);r&&t.push({threadId:n.id,...r})}B(e.state,e.view.dispatch,{highlights:t})},[e,a]);return t.current=u?{onActivate:e=>_(e,!1),onCommentShortcut:v}:{},G.useEffect(()=>{if(!e)return;let t=({transaction:e})=>{(e.docChanged||e.selectionSet)&&p(null)};return e.on(`transaction`,t),()=>{e.off(`transaction`,t)}},[e]),G.useEffect(()=>{if(!e)return;let t=()=>{n&&document.dispatchEvent(new CustomEvent(Q.ready,{detail:{collection:r,id:i,field:a,element:n}}))},o=t=>{let n=Dr(t);if(!n||!h(n)||!Or(n.threads))return;s.current=n.threads,d(Er(n.labels)?n.labels:null),y();let r=c.current,i=r?n.threads.find(e=>I(e.anchor,r)):void 0;i&&!e.isDestroyed&&(c.current=null,B(e.state,e.view.dispatch,{pending:null,activeThreadId:i.id}))},l=t=>{h(Dr(t))&&(e.isDestroyed||(c.current=null,B(e.state,e.view.dispatch,{pending:null,activeThreadId:null})))};return document.addEventListener(Q.threads,o),document.addEventListener(Q.closed,l),document.addEventListener(Q.start,t),t(),()=>{document.removeEventListener(Q.threads,o),document.removeEventListener(Q.closed,l),document.removeEventListener(Q.start,t)}},[r,e,i,a,h,n,y]),{labels:u,notice:f,startComment:v,syncAnchors:G.useCallback((t,n)=>{if(!e||e.isDestroyed||!u)return!0;let{doc:o}=e.state;if(!o.eq(n))return!1;let c=new Map(x(e.state).map(e=>[e.threadId,e])),l=[];for(let e of s.current){let{anchor:t}=e;if(e.status!==`open`||!Cr(t,a))continue;let n=c.get(e.id)??D(o,t);if(!n){e.anchorState!==`orphaned`&&l.push({threadId:e.id,anchor:t,anchorState:`orphaned`});continue}let r=t.type===`text`?ie(o,a,n.from,n.to):t;r&&(e.anchorState!==`orphaned`&&I(r,t)||l.push({threadId:e.id,anchor:r,anchorState:`attached`}))}if(l.length===0)return!0;let d=`/_emdash/api/content/${encodeURIComponent(r)}/${encodeURIComponent(i)}/threads/anchors`;return(async()=>{try{for(let e=0;e<l.length;e+=xr){let n=await fetch(d,{method:`PATCH`,credentials:`same-origin`,headers:{"Content-Type":`application/json`,"X-EmDash-Request":`1`},body:JSON.stringify({_rev:t,anchors:l.slice(e,e+xr)})});if(!n.ok)throw Error(`Anchor update failed: ${n.status}`)}}catch(e){console.error(`[emdash] Couldn't move comment anchors:`,e)}finally{document.dispatchEvent(new CustomEvent(Q.anchorsChanged,{detail:{collection:r,id:i}}))}})(),!0},[r,e,i,a,u])}}var Ar=`
	.emdash-inline-editor {
		--emdash-editorial-line: ${pt.line};
	}
	.emdash-inline-editor .emdash-editorial-text {
		text-decoration-line: underline;
		text-decoration-style: dotted;
		text-decoration-thickness: 2px;
		text-decoration-color: var(--emdash-editorial-line);
		text-decoration-skip-ink: none;
		text-underline-offset: 6px;
		cursor: pointer;
	}
	.emdash-inline-editor .emdash-editorial-text:is(.emdash-editorial-hover, .emdash-editorial-active) {
		text-decoration-style: solid;
		text-decoration-color: currentColor;
		background-color: ${pt.wash};
		border-radius: ${pt.radius};
	}
	.emdash-inline-editor .emdash-editorial-text.emdash-editorial-active {
		background-color: ${pt.activeWash};
	}
	.emdash-inline-editor .emdash-editorial-block {
		position: relative;
	}
	.emdash-inline-editor .emdash-editorial-block::before {
		position: absolute;
		inset-block: 0;
		inset-inline-start: -10px;
		z-index: 1;
		inline-size: 3px;
		background-color: var(--emdash-editorial-line);
		content: "";
		pointer-events: none;
	}
	.emdash-inline-editor .emdash-editorial-block.emdash-editorial-active::before {
		background-color: currentColor;
	}
	/* Forced colours drop the washes, so the open thread's text takes the system mark colours. */
	@media (forced-colors: active) {
		.emdash-inline-editor .emdash-editorial-text.emdash-editorial-active {
			background-color: Mark;
			color: MarkText;
		}
		.emdash-inline-editor .emdash-editorial-block::before {
			background-color: CanvasText;
		}
	}
`,jr=Symbol.for(`emdash:inline-code-block-lowlight`),Mr=globalThis,Nr=Mr[jr]??(()=>{let e=z(ne);return e.register({dockerfile:ae}),Mr[jr]=e,e})(),Pr={highlight(e,t){return Nr.highlight(Nr.registered(e)?e:`plaintext`,t)},highlightAuto(e){return Nr.highlight(`plaintext`,e)},listLanguages(){return Nr.listLanguages()},registered(e){return Nr.registered(e)}},Fr=[{id:`plaintext`,label:`Plain text`,aliases:[`text`,`plain`,`txt`]},{id:`astro`,label:`Astro`},{id:`bash`,label:`Bash`,aliases:[`sh`,`shell`,`zsh`]},{id:`c`,label:`C`},{id:`cpp`,label:`C++`,aliases:[`c++`]},{id:`csharp`,label:`C#`,aliases:[`cs`,`c#`]},{id:`css`,label:`CSS`},{id:`diff`,label:`Diff`,aliases:[`patch`]},{id:`dockerfile`,label:`Dockerfile`,aliases:[`docker`]},{id:`go`,label:`Go`,aliases:[`golang`]},{id:`graphql`,label:`GraphQL`,aliases:[`gql`]},{id:`html`,label:`HTML`},{id:`java`,label:`Java`},{id:`javascript`,label:`JavaScript`,aliases:[`js`]},{id:`json`,label:`JSON`},{id:`jsx`,label:`JSX`},{id:`kotlin`,label:`Kotlin`,aliases:[`kt`]},{id:`lua`,label:`Lua`},{id:`markdown`,label:`Markdown`,aliases:[`md`]},{id:`mdx`,label:`MDX`},{id:`php`,label:`PHP`},{id:`python`,label:`Python`,aliases:[`py`]},{id:`ruby`,label:`Ruby`,aliases:[`rb`]},{id:`rust`,label:`Rust`,aliases:[`rs`]},{id:`scss`,label:`SCSS`,aliases:[`sass`]},{id:`sql`,label:`SQL`},{id:`svelte`,label:`Svelte`},{id:`swift`,label:`Swift`},{id:`toml`,label:`TOML`},{id:`tsx`,label:`TSX`},{id:`typescript`,label:`TypeScript`,aliases:[`ts`]},{id:`vue`,label:`Vue`},{id:`xml`,label:`XML`},{id:`yaml`,label:`YAML`,aliases:[`yml`]},{id:`zig`,label:`Zig`}];function Ir(e){if(!e)return null;let t=e.trim().toLowerCase();if(!t)return null;for(let e of Fr)if(e.id===t||e.aliases?.includes(t))return e;return null}var Lr=/[^a-z0-9_-]+/g,Rr=/^-+|-+$/g;function zr(e){if(!e)return;let t=e.trim();if(!t)return;let n=Ir(t);return n?n.id:t.toLowerCase().replace(Lr,`-`).replace(Rr,``)||void 0}function Br(e){if(!e)return`Plain text`;let t=Ir(e);return t?t.label:e}async function Vr(e,t){if(navigator.clipboard?.writeText)try{await navigator.clipboard.writeText(e);return}catch{}if(!t())return;let n=document.activeElement,r=document.getSelection(),i=r?.rangeCount?r.getRangeAt(0).cloneRange():null,a=document.createElement(`textarea`);a.value=e,a.readOnly=!0,a.dataset.emdashClipboardFallback=``,a.style.position=`fixed`,a.style.opacity=`0`,document.body.append(a),a.select();try{if(!document.execCommand(`copy`))throw Error(`Clipboard copy failed`)}finally{a.remove(),n instanceof HTMLElement&&n.isConnected&&n.focus(),i&&(r?.removeAllRanges(),r?.addRange(i))}}function Hr({id:e}){return(0,K.jsx)(`datalist`,{id:e,children:Fr.map(e=>(0,K.jsx)(`option`,{value:e.id,label:e.label},e.id))})}var Ur={height:`1.75rem`,width:`1.75rem`,display:`inline-flex`,alignItems:`center`,justifyContent:`center`,border:`none`,background:`transparent`,cursor:`pointer`,color:`inherit`,borderRadius:`0.25rem`};function Wr(){return(0,K.jsx)(`svg`,{width:`14`,height:`14`,viewBox:`0 0 24 24`,fill:`none`,stroke:`currentColor`,strokeWidth:`2.5`,strokeLinecap:`round`,strokeLinejoin:`round`,"aria-hidden":`true`,children:(0,K.jsx)(`polyline`,{points:`20 6 9 17 4 12`})})}function Gr(){return(0,K.jsxs)(`svg`,{width:`14`,height:`14`,viewBox:`0 0 24 24`,fill:`none`,stroke:`currentColor`,strokeWidth:`2.5`,strokeLinecap:`round`,strokeLinejoin:`round`,"aria-hidden":`true`,children:[(0,K.jsx)(`line`,{x1:`18`,y1:`6`,x2:`6`,y2:`18`}),(0,K.jsx)(`line`,{x1:`6`,y1:`6`,x2:`18`,y2:`18`})]})}function Kr({node:e,updateAttributes:t}){let[n,r]=G.useState(!1),[i,a]=G.useState(`idle`),o=typeof e.attrs.language==`string`?e.attrs.language:``,[s,c]=G.useState(o),l=G.useRef(null),u=G.useRef(null),d=G.useRef(null),f=G.useRef(0),p=G.useId();G.useEffect(()=>{n||c(o)},[o,n]);let m=G.useCallback(()=>{c(o),r(!0),setTimeout(()=>l.current?.focus(),0)},[o]),h=G.useCallback(()=>{r(!1),c(o)},[o]),g=G.useCallback(()=>{t({language:zr(s)??null}),r(!1)},[s,t]),_=e=>{e.key===`Enter`?(e.preventDefault(),g()):e.key===`Escape`&&(e.preventDefault(),h())};G.useEffect(()=>{if(!n)return;let e=e=>{let t=e.target instanceof Node?e.target:null;u.current&&t&&!u.current.contains(t)&&h()};return document.addEventListener(`mousedown`,e),()=>document.removeEventListener(`mousedown`,e)},[n,h]),G.useEffect(()=>()=>{f.current+=1,d.current&&clearTimeout(d.current)},[]);let v=G.useCallback(async()=>{let t=++f.current;a(`idle`);try{if(await Vr(e.textContent,()=>t===f.current),t!==f.current)return;a(`copied`),d.current&&clearTimeout(d.current),d.current=setTimeout(a,1500,`idle`)}catch{if(t!==f.current)return;d.current&&clearTimeout(d.current),a(`failed`)}},[e.textContent]),y=Br(o),b=i===`copied`,x=i===`failed`;return(0,K.jsxs)(w,{className:`emdash-inline-code-block`,"data-language":o||void 0,children:[(0,K.jsx)(Hr,{id:p}),(0,K.jsx)(`pre`,{className:`emdash-code-block`,children:(0,K.jsx)(R,{as:`code`})}),(0,K.jsxs)(`div`,{className:`emdash-inline-code-block-controls-wrap`,"data-persistent":n||i!==`idle`?`true`:`false`,contentEditable:!1,children:[n?(0,K.jsxs)(`div`,{ref:u,className:`emdash-inline-code-block-popover`,style:{display:`flex`,alignItems:`center`,gap:`0.25rem`,padding:`0.25rem`,borderRadius:`0.375rem`,boxShadow:`0 4px 12px rgba(0,0,0,0.1)`},children:[(0,K.jsx)(`input`,{ref:l,type:`text`,list:p,value:s,onChange:e=>c(e.target.value),onKeyDown:_,className:`emdash-inline-code-block-language-input`,placeholder:`Language`,"aria-label":`Language`,style:{height:`1.75rem`,fontSize:`0.75rem`,padding:`0 0.5rem`,borderRadius:`0.25rem`}}),(0,K.jsx)(`button`,{type:`button`,onMouseDown:e=>e.preventDefault(),onClick:g,title:`Apply language`,"aria-label":`Apply language`,style:Ur,children:(0,K.jsx)(Wr,{})}),(0,K.jsx)(`button`,{type:`button`,onMouseDown:e=>e.preventDefault(),onClick:h,title:`Cancel`,"aria-label":`Cancel`,style:Ur,children:(0,K.jsx)(Gr,{})})]}):(0,K.jsxs)(`div`,{className:`emdash-inline-code-block-chip`,style:{display:`inline-flex`,maxWidth:`min(100%, calc(100vw - 1rem))`,height:`26px`,fontSize:`13px`},children:[(0,K.jsxs)(`button`,{type:`button`,onMouseDown:e=>e.preventDefault(),onClick:m,title:`Set language`,"aria-label":`Set language (current: ${y})`,style:{minWidth:0,flexShrink:1,display:`inline-flex`,alignItems:`center`,gap:`0.25rem`,padding:`0 0.5rem`,border:0,background:`transparent`,color:`inherit`,font:`inherit`},children:[(0,K.jsx)(`span`,{style:{overflow:`hidden`,textOverflow:`ellipsis`,whiteSpace:`nowrap`},children:o?y:`Set language`}),(0,K.jsx)(`span`,{style:{flexShrink:0},"aria-hidden":`true`,children:`⌄`})]}),(0,K.jsx)(`button`,{type:`button`,onMouseDown:e=>e.preventDefault(),onClick:v,title:x?`Retry copy`:b?`Copied`:`Copy code`,"aria-label":x?`Retry copy`:`Copy code`,style:{...Ur,height:`26px`,width:`26px`,flexShrink:0,borderInlineStart:`1px solid var(--emdash-code-border)`},children:(0,K.jsx)(`span`,{"aria-hidden":`true`,children:b?(0,K.jsx)(Wr,{}):x?(0,K.jsx)(Gr,{}):`⧉`})})]}),(0,K.jsx)(`span`,{role:`status`,"aria-live":`polite`,style:{position:`absolute`,width:1,height:1,overflow:`hidden`,clipPath:`inset(50%)`},children:x?`Copy failed`:b?`Copied`:``})]})]})}var qr=A.extend({addKeyboardShortcuts(){let e=this.parent?.()??{},t=()=>{let{$from:e,$to:t}=this.editor.state.selection;return e.parent.type===this.type&&e.sameParent(t)};return{...e,"Mod-a":()=>{if(!t())return!1;let{$from:e}=this.editor.state.selection;return this.editor.commands.setTextSelection({from:e.start(),to:e.end()})},Tab:n=>t()?e.Tab?.(n)??!1:!1,"Shift-Tab":n=>t()?e[`Shift-Tab`]?.(n)??!1:!1}},addNodeView(){return ee(Kr)}}).configure({lowlight:Pr,defaultLanguage:`plaintext`,enableTabIndentation:!0,tabSize:4}),Jr=`Table (edit in admin)`,Yr=new Set([`iframe`,`video`]);function Xr(e,t){return({node:n})=>{let r=document.createElement(`div`);r.className=`emdash-plugin-block-placeholder`,r.setAttribute(`contenteditable`,`false`),r.setAttribute(e,`true`);let i=e=>{let n=e.attrs.blockType;typeof n==`string`&&(r.dataset.blockType=n),r.textContent=t(e)};return i(n),{dom:r,update:e=>e.type===n.type&&(i(e),!0),ignoreMutation:()=>!0}}}function Zr(e){return`Plugin block: ${e||`Block`} (edit in admin)`}var Qr=ce.extend({addNodeView(){return Xr(`data-emdash-plugin-block`,e=>Zr(typeof e.attrs.blockType==`string`?e.attrs.blockType:``))}}),$r=V.extend({draggable:!0,addNodeView(){return Xr(`data-emdash-html-block`,()=>`HTML block (edit in admin)`)}}),ei=C.extend({addNodeView(){return Xr(`data-emdash-plugin-block`,()=>Zr(`gallery`))}}),ti=g.extend({draggable:!0,addNodeView(){return Xr(`data-emdash-plugin-block`,()=>Zr(`iframe`))}}),ni=u.extend({draggable:!0,addNodeView(){return Xr(`data-emdash-plugin-block`,()=>Zr(`video`))}}),ri=e.extend({atom:!0,selectable:!0,draggable:!0,addOptions(){return{...this.parent(),placeholder:Jr}},addNodeView(){let{placeholder:e}=this.options;return Xr(`data-emdash-table-block`,()=>e)},addProseMirrorPlugins(){return[...this.parent?.()??[],new d({props:{handleDOMEvents:{cut:(e,t)=>{let n=!1;return e.state.selection.content().content.descendants(e=>(n||=e.type.name===`table`,!n)),n?(t.preventDefault(),!0):!1}}}})]}});function ii({tablePlaceholder:e=Jr}={}){let t={starterKit:M.configure({link:{HTMLAttributes:{class:`underline text-blue-600 dark:text-blue-400`}}}),codeBlock:qr,image:Kn,htmlBlock:$r,iframeBlock:ti,videoBlock:ni,gallery:ei,pluginBlock:Qr,table:ri.configure({placeholder:e})};return[...P().map(e=>t[e.name]??e),_]}var ai=lt(dt(),1),oi=`Basic blocks`,si=/\s+/,ci=/^\s/;function $(e,t){let n=Yt.find(t=>t.id===e);if(!n)throw Error(`Unknown block type: ${e}`);return{...t,title:n.label,icon:n.icon,markdown:n.markdown,category:oi,command:({editor:t,range:n})=>cn(t,e,n)}}var li=[$(`paragraph`,{id:`paragraph`,description:`Start writing with plain text`,aliases:[`text`,`plain`,`p`]}),$(`heading1`,{id:`heading1`,description:`Large section heading`,aliases:[`h1`,`title`]}),$(`heading2`,{id:`heading2`,description:`Medium section heading`,aliases:[`h2`,`subtitle`]}),$(`heading3`,{id:`heading3`,description:`Small section heading`,aliases:[`h3`]}),$(`bulletList`,{id:`bulletList`,description:`Create a bullet list`,aliases:[`ul`,`unordered`,`bulleted`]}),$(`orderedList`,{id:`numberedList`,description:`Create a numbered list`,aliases:[`ol`,`ordered`]}),$(`blockquote`,{id:`quote`,description:`Insert a blockquote`,aliases:[`blockquote`,`cite`]}),$(`codeBlock`,{id:`codeBlock`,description:`Insert a code block`,aliases:[`pre`,`snippet`,"```"]}),{id:`divider`,title:`Divider`,description:`Insert a horizontal rule`,icon:Me,aliases:[`hr`,`---`,`—-`,`separator`,`line`],markdown:`---`,category:oi,command:({editor:e,range:t})=>{e.chain().focus().deleteRange(t).setHorizontalRule().run()}},$(`heading4`,{id:`heading4`,description:`Smaller section heading`,aliases:[`h4`],searchOnly:!0}),$(`heading5`,{id:`heading5`,description:`Minor section heading`,aliases:[`h5`],searchOnly:!0}),$(`heading6`,{id:`heading6`,description:`Smallest section heading`,aliases:[`h6`],searchOnly:!0}),{id:`image`,title:`Image`,description:`Insert an image`,icon:ue,aliases:[`img`,`photo`,`picture`],category:`Media`,command:({editor:e,range:t,openImagePicker:n})=>{e.chain().deleteRange(t).run(),n()}},{id:`htmlBlock`,title:`HTML`,description:`Insert raw HTML`,icon:Te,aliases:[`html`,`raw`,`markup`],category:`Advanced`,command:({editor:e,range:t})=>{e.chain().focus().deleteRange(t).insertContent({type:`htmlBlock`,attrs:{html:``,isolated:!0}}).run()}}];function ui(e,t,n,r=[]){let i=e.toLowerCase().trim();if(!i)return 1;let a=t.toLowerCase(),o=r.map(e=>e.toLowerCase());if(o.includes(i))return 100;if(a===i)return 95;if(a.startsWith(i))return 90;let s=a.split(si);if(i.length>1&&s.map(e=>e[0]).join(``).startsWith(i))return 85;if(s.some(e=>e.startsWith(i)))return 80;if(o.some(e=>e.startsWith(i)))return 70;if(i.length<3)return 0;if(a.includes(i))return 60;if(n.toLowerCase().includes(i))return 40;let c=0;for(let e of a)if(e===i[c]&&c++,c===i.length)return 20;return 0}function di(e){if(!e.trim()){let e=li.filter(e=>!e.searchOnly),t=[...new Set(e.map(e=>e.category))];return e.toSorted((e,n)=>t.indexOf(e.category)-t.indexOf(n.category))}return li.map((t,n)=>({item:t,order:n,score:ui(e,t.title,t.description,[...t.aliases??[],...t.markdown?[t.markdown]:[]])})).filter(e=>e.score>0).toSorted((e,t)=>t.score-e.score||e.order-t.order).map(e=>e.item)}var fi={isOpen:!1,items:[],selectedIndex:0,clientRect:null,range:null,query:``,dismissedSlashFrom:null};function pi(e){let{onStateChange:t,getState:n,onCommand:r,onDismiss:i}=e;return se.create({name:`slashCommands`,onTransaction(){let e=n();if(e.dismissedSlashFrom===null)return;let r=Math.min(e.dismissedSlashFrom+1,this.editor.state.doc.content.size);this.editor.state.doc.textBetween(e.dismissedSlashFrom,r)!==`/`&&t(e=>({...e,dismissedSlashFrom:null}))},addProseMirrorPlugins(){return[qt({editor:this.editor,char:`/`,startOfLine:!0,decorationClass:`emdash-slash-query`,command:({props:e})=>r(e),items:({query:e})=>di(e),allowSpaces:!0,allow:({state:e,range:t})=>{if(n().dismissedSlashFrom===t.from)return!1;let r=e.doc.textBetween(t.from+1,t.to);return!ci.test(r)&&(!si.test(r)||di(r).length>0)},render:()=>({onStart:e=>{t({isOpen:!0,items:e.items,selectedIndex:0,clientRect:e.clientRect??null,range:e.range,query:e.query,dismissedSlashFrom:null})},onUpdate:e=>{t(t=>({...t,items:e.items,selectedIndex:0,clientRect:e.clientRect??null,range:e.range,query:e.query,dismissedSlashFrom:null}))},onKeyDown:({event:e})=>{if(e.key===`Escape`||e.key===`Tab`)return i(),e.key===`Escape`;let{items:a,selectedIndex:o}=n();if(e.key===`ArrowUp`||e.key===`ArrowDown`){if(a.length===0)return!0;let n=e.key===`ArrowUp`?-1:1;return t(e=>({...e,selectedIndex:(e.selectedIndex+n+a.length)%a.length})),!0}if(e.key===`Enter`){let e=a[o];return e?(r(e),!0):!1}return!1},onExit:()=>{t(e=>({...e,isOpen:!1}))}})})]}})}function mi({editor:e,uiRoot:t,state:n,onCommand:r,onClose:i,setSelectedIndex:a}){let o=G.useRef(null),s=G.useRef(null),{refs:c,floatingStyles:l,context:u,isPositioned:d,middlewareData:f}=Ot({open:n.isOpen,placement:`bottom-start`,strategy:`fixed`,transform:!1,middleware:[Xe(6),et({padding:8,fallbackAxisSideDirection:`none`}),We({padding:8}),rt({padding:8,apply:({availableHeight:e,elements:t})=>{t.floating.style.maxHeight=`${Math.min(336,Math.max(0,e))}px`}}),Ze(),xt()],whileElementsMounted:Ne}),{isMounted:p,status:m}=ft(u,{duration:{open:100,close:75}}),{clientRect:h}=n,g=G.useRef(null);G.useLayoutEffect(()=>{c.setPositionReference(h?{getBoundingClientRect:()=>(g.current=h()??g.current,g.current??new DOMRect),contextElement:e.view.dom}:null)},[h,e,c]);let _=G.useRef(null);G.useEffect(()=>{if(!n.isOpen)return;let e=_.current===n.selectedIndex;if(_.current=null,e)return;let t=o.current,r=t?.querySelector(`[data-index="${n.selectedIndex}"]`);if(!t||!r)return;if(n.selectedIndex===0){t.scrollTop=0;return}let i=r.previousElementSibling,a=(i?.classList.contains(`emdash-slash-menu-group-label`)?i:r).getBoundingClientRect().top,{bottom:s}=r.getBoundingClientRect(),c=t.getBoundingClientRect(),l=Number.parseFloat(getComputedStyle(t).scrollPaddingTop)||0;a<c.top+l?t.scrollTop-=c.top+l-a:s>c.bottom-l&&(t.scrollTop+=s-(c.bottom-l))},[n.selectedIndex,n.isOpen]);let v=G.useRef(!1);if(G.useEffect(()=>{n.isOpen||(v.current=!1)},[n.isOpen]),G.useEffect(()=>{if(!n.isOpen)return;let e=e=>{e.target instanceof Node&&s.current?.contains(e.target)||i()};return document.addEventListener(`pointerdown`,e,!0),()=>document.removeEventListener(`pointerdown`,e,!0)},[i,n.isOpen]),!p||!h)return null;let y=n.items[n.selectedIndex],b=[];return n.items.forEach((e,t)=>{let r=n.query?`results`:e.category,i=b.find(e=>e.key===r);i?i.entries.push({item:e,index:t}):b.push({key:r,label:e.category,entries:[{item:e,index:t}]})}),(0,ai.createPortal)((0,K.jsxs)(`div`,{ref:e=>{s.current=e,c.setFloating(e)},style:{...l,..._t(f.transformOrigin),visibility:(d||m===`close`)&&!f.hide?.referenceHidden?`visible`:`hidden`},role:`dialog`,className:`emdash-slash-menu`,"data-status":m,"aria-label":`Insert block`,onPointerMove:()=>{v.current=!0},children:[y&&(0,K.jsxs)(`span`,{className:`emdash-inline-ui-sr-only`,role:`status`,children:[`Selected `,y.title]}),(0,K.jsx)(`div`,{ref:o,className:`emdash-slash-menu-viewport`,children:n.items.length===0?(0,K.jsx)(`p`,{className:`emdash-slash-menu-empty`,children:`No results`}):b.map(e=>(0,K.jsxs)(`div`,{role:`group`,"aria-label":n.query?void 0:e.label,children:[!n.query&&(0,K.jsx)(`div`,{"aria-hidden":`true`,className:`emdash-slash-menu-group-label`,children:e.label}),e.entries.map(({item:e,index:t})=>(0,K.jsxs)(`button`,{type:`button`,tabIndex:-1,"data-index":t,"aria-current":t===n.selectedIndex?`true`:void 0,className:`emdash-slash-menu-item`,onPointerDown:e=>e.preventDefault(),onClick:()=>r(e),onMouseEnter:()=>{v.current&&t!==n.selectedIndex&&(_.current=t,a(t))},children:[(0,K.jsx)(e.icon,{className:`emdash-slash-menu-icon`,"aria-hidden":`true`}),(0,K.jsx)(`span`,{className:`emdash-slash-menu-title`,children:e.title}),e.markdown&&(0,K.jsx)(`span`,{"aria-hidden":`true`,className:`emdash-slash-menu-markdown`,children:(0,K.jsx)(`bdi`,{dir:`ltr`,children:e.markdown})})]},e.id))]},e.key))}),(0,K.jsxs)(`div`,{className:`emdash-slash-menu-footer`,children:[(0,K.jsx)(`span`,{className:`emdash-slash-menu-footer-text`,"aria-hidden":`true`,children:y?y.description:`Type to filter`}),(0,K.jsx)(`span`,{className:`emdash-slash-menu-esc`,"aria-hidden":`true`,children:(0,K.jsx)(`bdi`,{dir:`ltr`,children:`esc`})})]})]}),t)}async function hi(e){try{let t=await e.json();if(!t||typeof t!=`object`||!(`data`in t))return;let{data:n}=t;return!n||typeof n!=`object`||!(`_rev`in n)?void 0:typeof n._rev==`string`?n._rev:void 0}catch{return}}function gi(e){return e.toLowerCase().startsWith(`ar`)?`لا يمكن إفلات الملفات أو لصقها هنا. اكتب /image لاختيار صورة من مكتبة الوسائط.`:`Files can’t be dropped or pasted here. Type /image to choose an image from the media library.`}function _i(e){if(!e)return!1;if(e.files.length>0)return!0;for(let t=0;t<e.items.length;t++)if(e.items[t]?.kind===`file`)return!0;return!1}function vi(e){let t=(e,t)=>_i(t.dataTransfer)?(t.preventDefault(),!0):!1;return{handleDOMEvents:{dragenter:t,dragover:t,drop:(t,n)=>_i(n.dataTransfer)?(n.preventDefault(),e(),!0):!1,paste:(t,n)=>_i(n.clipboardData)?(n.preventDefault(),e(),!0):!1}}}function yi({value:e,collection:t,entryId:n,field:r,tablePlaceholder:i=Jr}){let a=G.useRef(e),s=G.useRef(null),c=G.useRef(!1),l=G.useRef(null),[u,d]=G.useState(null),[f,p]=G.useState(null),m=G.useCallback(()=>{let e=document.documentElement.lang||navigator.language;p(t=>({message:gi(e),version:(t?.version??0)+1}))},[]),h=G.useMemo(()=>vi(m),[m]),g=yt(),[_,v]=G.useState(fi),x=G.useRef(_),S=G.useCallback(e=>{let t=typeof e==`function`?e(x.current):e;x.current=t,v(t)},[]),C=G.useRef({run:e=>{},dismiss:()=>{}}),w=G.useRef({}),T=G.useMemo(()=>b(w),[]),[D,k]=G.useState(null),A=G.useRef(()=>{}),j=G.useRef(()=>!0),M=G.useRef(null),[N]=G.useState(()=>{try{return{content:E(e||[],Yr),error:null}}catch(e){if(e instanceof o||e instanceof y)return{content:{type:`doc`,content:[{type:`paragraph`}]},error:e};throw e}}),ee=N.content,P=N.error,[F,ne]=G.useState(null),I=G.useCallback(()=>{let e=l.current;return e?O(e.getJSON()):a.current},[]),L=G.useCallback(async e=>{if(P||c.current&&!e?.keepalive)return;let i=l.current?.state.doc;if(!i||!s.current)return;if(i.eq(s.current)){let e=M.current;e&&j.current(e.rev,i)&&(M.current=null);return}c.current=!0;let u=()=>{},d=new Promise(e=>{u=()=>e()});document.dispatchEvent(new CustomEvent(`emdash:save-pending`,{detail:{done:d}}));try{let o=I(),c=await fetch(`/_emdash/api/content/${encodeURIComponent(t)}/${encodeURIComponent(n)}`,{method:`PUT`,credentials:`same-origin`,headers:{"Content-Type":`application/json`,"X-EmDash-Request":`1`},body:JSON.stringify({data:{[r]:o},skipRevision:!0}),keepalive:e?.keepalive??!1});if(c.ok){ne(null),a.current=o,s.current=i;let e=await hi(c);M.current=j.current(e,i)?null:{rev:e},document.dispatchEvent(new CustomEvent(`emdash:save`,{detail:{state:`saved`}})),document.dispatchEvent(new CustomEvent(`emdash:content-changed`,{detail:{collection:t,id:n}}))}else ne(`Save failed: ${c.status}`),document.dispatchEvent(new CustomEvent(`emdash:save`,{detail:{state:`error`}})),console.error(`Save failed:`,c.status)}catch(e){ne(e instanceof o?`Save failed: unsupported formatting (${e.marks.join(`, `)}).`:`Save failed. Please try again.`),document.dispatchEvent(new CustomEvent(`emdash:save`,{detail:{state:`error`}})),console.error(`Save failed:`,e)}finally{c.current=!1,u()}},[t,n,r,I,P]);G.useEffect(()=>{let e=()=>void L({keepalive:!0});return window.addEventListener(`pagehide`,e),()=>window.removeEventListener(`pagehide`,e)},[L]);let ie=G.useMemo(()=>pi({onStateChange:S,getState:()=>x.current,onCommand:e=>C.current.run(e),onDismiss:()=>C.current.dismiss()}),[S]),ae=G.useMemo(()=>ii({tablePlaceholder:i}),[i]),R=oe({extensions:[...ae,At.configure({includeChildren:!0,placeholder:({node:e})=>e.type.name===`paragraph`?`Type / for commands...`:``}),te,T,ie],content:ee,immediatelyRender:!1,editorProps:{attributes:{"aria-label":`Rich text editor`,class:`prose prose-sm sm:prose-base dark:prose-invert max-w-none emdash-inline-editor`,dir:`auto`},...h},onUpdate:()=>{document.dispatchEvent(new CustomEvent(`emdash:save`,{detail:{state:`unsaved`}}))}}),z=kr({editor:R,bridge:w,root:D,collection:t,entryId:n,field:r,beforeDraft:G.useCallback(()=>A.current(),[])});A.current=()=>void L(),j.current=z.syncAnchors,G.useEffect(()=>{l.current=R,R&&!s.current&&(R.view.dispatch(R.state.tr.setMeta(`preventUpdate`,!0).setMeta(`addToHistory`,!1)),s.current=R.state.doc)},[R]);let B=G.useCallback(e=>{let{range:t}=x.current;R&&t&&(e.command({editor:R,range:t,openImagePicker:()=>d(R.state.selection.from)}),S(e=>({...e,isOpen:!1})))},[R,S]),se=G.useCallback(()=>{let{range:e}=x.current;S(t=>({...t,isOpen:!1,dismissedSlashFrom:e?e.from:t.dismissedSlashFrom})),R&&e&&Kt(R.view)},[R,S]);C.current={run:B,dismiss:se};let ce=u!==null;G.useEffect(()=>{if(!R||!ce)return;let e=({transaction:e})=>{e.docChanged&&d(t=>t===null?t:e.mapping.map(t))};return R.on(`transaction`,e),()=>{R.off(`transaction`,e)}},[R,ce]);let le=G.useMemo(()=>R&&u!==null?{getBoundingClientRect:()=>{if(R.isDestroyed)return new DOMRect;let{view:e}=R,t=e.coordsAtPos(Math.min(u,e.state.doc.content.size));return new DOMRect(t.left,t.top,0,t.bottom-t.top)},contextElement:R.view.dom}:null,[R,u]),V=G.useCallback(e=>{let t=e.relatedTarget instanceof HTMLElement?e.relatedTarget:null;if(t&&e.currentTarget.contains(t)||t?.hasAttribute(`data-emdash-clipboard-fallback`)||t&&g?.contains(t))return;let n=e.nativeEvent;queueMicrotask(()=>{!R||R.isDestroyed||R.view.hasFocus()||g?.contains(document.activeElement)||R.view.dispatch(R.state.tr.setMeta(`blur`,{event:n}))}),L()},[R,L,g]);return!R||!g?null:(0,K.jsxs)(`div`,{ref:k,onBlur:V,children:[P instanceof o?(0,K.jsxs)(`div`,{className:`emdash-inline-editor-error`,role:`alert`,dir:`auto`,children:[`This field can’t be edited here because it contains unsupported Portable Text marks:`,` `,P.marks.join(`, `),`.`]}):P?(0,K.jsx)(`div`,{className:`emdash-inline-editor-error`,role:`alert`,dir:`auto`,children:`This field can’t be edited here because it contains a table the editor can’t open. Edit it in the admin.`}):(0,K.jsxs)(K.Fragment,{children:[(0,K.jsx)(br,{editor:R,uiRoot:g,onImageReplaced:()=>void L(),comment:z.labels?{label:z.labels.commentOnSelection,onClick:z.startComment}:void 0}),(0,K.jsx)(re,{editor:R})]}),F?(0,K.jsx)(`div`,{className:`emdash-inline-editor-error`,role:`alert`,dir:`auto`,children:F}):null,f?(0,K.jsx)(`div`,{className:`emdash-inline-editor-guidance`,role:`status`,"aria-live":`polite`,dir:`auto`,children:f.message},f.version):null,z.notice?(0,K.jsx)(`div`,{className:`emdash-inline-editor-guidance`,role:`status`,"aria-live":`polite`,dir:`auto`,children:z.notice}):null,(0,K.jsx)(mi,{editor:R,uiRoot:g,state:_,onCommand:B,onClose:se,setSelectedIndex:e=>S(t=>({...t,selectedIndex:e}))}),u!==null&&le&&(0,K.jsx)(kn,{uiRoot:g,reference:le,gap:6,label:`Insert image`,onChoose:e=>{Bn(R,u,e),R.view.focus(),d(null),L()},onClose:e=>{e!==`blur`&&R.view.focus(),d(null)}}),(0,K.jsx)(`style`,{children:`
				.emdash-inline-code-block {
					position: relative;
					margin-block: 1rem;
					--emdash-code-background: var(--emdash-inline-code-background, #f7f7f5);
					--emdash-code-foreground: var(--emdash-inline-code-foreground, #24292f);
					--emdash-code-muted: var(--emdash-inline-code-muted, #57606a);
					--emdash-code-keyword: var(--emdash-inline-code-keyword, #b8172a);
					--emdash-code-string: var(--emdash-inline-code-string, #0a3069);
					--emdash-code-number: var(--emdash-inline-code-number, #0550ae);
					--emdash-code-title: var(--emdash-inline-code-title, #7545c7);
					--emdash-code-border: var(--emdash-inline-code-border, #7d8590);
					--emdash-code-control-background: var(
						--emdash-inline-code-control-background,
						var(--emdash-inline-bg, #ffffff)
					);
					--emdash-code-control-foreground: var(
						--emdash-inline-code-control-foreground,
						#24292f
					);
					--emdash-code-focus: var(--emdash-inline-code-focus, #0550ae);
				}
				.emdash-inline-code-block .emdash-code-block {
					margin: 0;
					padding: 1rem;
					padding-block: 30px !important;
					border: 0 !important;
					border-radius: 0.5rem;
					background: var(--emdash-code-background) !important;
					color: var(--emdash-code-foreground) !important;
					caret-color: var(--emdash-code-foreground) !important;
					overflow-x: auto;
				}
				.emdash-inline-code-block .emdash-code-block code {
					background: transparent !important;
					color: inherit !important;
					font-size: 13px !important;
				}
				.emdash-inline-code-block :is(.hljs-comment, .hljs-quote) {
					color: var(--emdash-code-muted);
				}
				.emdash-inline-code-block
					:is(.hljs-keyword, .hljs-literal, .hljs-selector-tag, .hljs-section, .hljs-link, .hljs-deletion) {
					color: var(--emdash-code-keyword);
				}
				.emdash-inline-code-block
					:is(.hljs-string, .hljs-attr, .hljs-attribute, .hljs-symbol, .hljs-bullet, .hljs-addition) {
					color: var(--emdash-code-string);
				}
				.emdash-inline-code-block :is(.hljs-number, .hljs-meta) {
					color: var(--emdash-code-number);
				}
				.emdash-inline-code-block
					:is(.hljs-title, .hljs-name, .hljs-type, .hljs-built_in, .hljs-selector-id, .hljs-selector-class) {
					color: var(--emdash-code-title);
				}
				.emdash-inline-code-block-popover,
				.emdash-inline-code-block-chip {
					box-sizing: border-box;
					border: 1px solid var(--emdash-code-border);
					background: var(--emdash-code-control-background);
					color: var(--emdash-code-control-foreground);
				}
				.emdash-inline-code-block-controls-wrap {
					position: absolute;
					inset-block-start: 0;
					inset-inline-end: 0.25rem;
					z-index: 100;
					max-inline-size: min(calc(100% - 0.25rem), calc(100vw - 1rem));
					opacity: 0;
					pointer-events: none;
					user-select: none;
					transition: opacity 120ms ease-out;
				}
				.emdash-inline-code-block:hover .emdash-inline-code-block-controls-wrap,
				.emdash-inline-code-block:focus-within .emdash-inline-code-block-controls-wrap,
				.emdash-inline-code-block-controls-wrap[data-persistent="true"] {
					opacity: 1;
					pointer-events: auto;
				}
				.emdash-inline-code-block-popover {
					inline-size: min(14rem, 100%, calc(100vw - 1rem));
				}
				.emdash-inline-code-block-language-input {
					min-inline-size: 0;
					flex: 1;
					border: 1px solid var(--emdash-code-border);
					background: transparent;
					color: inherit;
				}
				.emdash-inline-code-block-controls-wrap button:focus-visible,
				.emdash-inline-code-block-language-input:focus-visible {
					outline: 2px solid var(--emdash-code-focus);
					outline-offset: 2px;
				}
				@media (hover: none), (pointer: coarse) {
					.emdash-inline-code-block-controls-wrap {
						opacity: 1;
						pointer-events: auto;
					}
				}
				@media (prefers-reduced-motion: reduce) {
					.emdash-inline-code-block-controls-wrap {
						transition: none;
					}
				}
				@media (prefers-color-scheme: dark) {
					.emdash-inline-code-block {
						--emdash-code-background: var(--emdash-inline-code-background, #202020);
						--emdash-code-foreground: var(--emdash-inline-code-foreground, #f0f3f6);
						--emdash-code-muted: var(--emdash-inline-code-muted, #c9d1d9);
						--emdash-code-keyword: var(--emdash-inline-code-keyword, #ffc1bb);
						--emdash-code-string: var(--emdash-inline-code-string, #b9ddff);
						--emdash-code-number: var(--emdash-inline-code-number, #a8d5ff);
						--emdash-code-title: var(--emdash-inline-code-title, #e5ccff);
						--emdash-code-border: var(--emdash-inline-code-border, #6e7681);
						--emdash-code-control-background: var(
							--emdash-inline-code-control-background,
							var(--emdash-inline-bg, #161b22)
						);
						--emdash-code-control-foreground: var(
							--emdash-inline-code-control-foreground,
							#f0f3f6
						);
						--emdash-code-focus: var(--emdash-inline-code-focus, #a8d5ff);
					}
				}
				.emdash-inline-editor .emdash-slash-query {
					margin-inline: -0.25em;
					padding: 0.125em 0.25em;
					border-radius: 0.375rem;
					background: color-mix(in srgb, currentColor 8%, transparent);
				}
				.emdash-inline-editor .emdash-slash-query.is-empty::after {
					content: "Type to search";
					color: color-mix(in srgb, currentColor 45%, transparent);
					pointer-events: none;
				}
				${Et}
				${An}
				${Yn}
				${Ar}
				.emdash-inline-editor:focus {
					outline: none;
				}
				.emdash-inline-editor:focus p.is-editor-empty {
					display: flow-root;
				}
				.emdash-inline-editor:focus p.is-editor-empty::before {
					content: attr(data-placeholder);
					float: inline-start;
					width: 100%;
					margin-inline-end: -100%;
					opacity: 0.5;
					pointer-events: none;
				}
				.emdash-inline-editor-guidance {
					margin-block-start: 0.75rem;
					padding-block: 0.625rem;
					padding-inline: 0.875rem;
					border: 1px solid #bfdbfe;
					border-radius: 0.5rem;
					background: #eff6ff;
					color: #1e3a8a;
					font-size: 0.875rem;
					font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
					line-height: 1.4;
					text-align: start;
				}
				.emdash-inline-editor-error {
					margin-block-start: 0.75rem;
					padding-block: 0.625rem;
					padding-inline: 0.875rem;
					border: 1px solid #fecaca;
					border-radius: 0.5rem;
					background: #fef2f2;
					color: #991b1b;
					font-size: 0.875rem;
					font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
					line-height: 1.4;
					text-align: start;
				}
				.emdash-plugin-block-placeholder {
					margin: 0.75rem 0;
					padding: 0.625rem 0.875rem;
					border: 1px dashed #d1d5db;
					border-radius: 0.5rem;
					background: #f9fafb;
					color: #4b5563;
					font-size: 0.875rem;
					font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
					user-select: none;
				}
				@media (prefers-color-scheme: dark) {
					.emdash-inline-editor-guidance {
						border-color: #1e40af;
						background: #172554;
						color: #dbeafe;
					}
					.emdash-inline-editor-error {
						border-color: #991b1b;
						background: #450a0a;
						color: #fee2e2;
					}
					.emdash-plugin-block-placeholder {
						border-color: #374151;
						background: #111827;
						color: #9ca3af;
					}
				}
			`})]})}export{yi as InlinePortableTextEditor,vi as _createUnsupportedFileHandlers};