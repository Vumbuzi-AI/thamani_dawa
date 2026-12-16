import{a as e,n as t,t as n}from"./react-dom.BH9qtNIU.js";import{Ai as r,Bi as i,Fi as a,Hi as o,Ii as s,Li as c,Mi as l,Ni as u,Pi as d,Ri as f,Si as p,Vi as m,_i as h,cr as g,gi as _,ji as v,mi as y,pi as b,vi as x,yi as S,zi as C}from"./index.es.vhTp0__r.js";var w=e(t(),1),T=`input:not([inert]):not([inert] *),select:not([inert]):not([inert] *),textarea:not([inert]):not([inert] *),a[href]:not([inert]):not([inert] *),area[href]:not([inert]):not([inert] *),button:not([inert]):not([inert] *),[tabindex]:not(slot):not([inert]):not([inert] *),audio[controls]:not([inert]):not([inert] *),video[controls]:not([inert]):not([inert] *),[contenteditable]:not([contenteditable="false"]):not([inert]):not([inert] *),details>summary:first-of-type:not([inert]):not([inert] *),details:not([inert]):not([inert] *)`,E=typeof Element>`u`,D=E?function(){}:Element.prototype.matches||Element.prototype.msMatchesSelector||Element.prototype.webkitMatchesSelector,O=!E&&Element.prototype.getRootNode?function(e){return e==null||e.getRootNode==null?void 0:e.getRootNode()}:function(e){return e?.ownerDocument},k=function(e,t){t===void 0&&(t=!0);var n=e==null||e.getAttribute==null?void 0:e.getAttribute(`inert`);return n===``||n===`true`||t&&e&&(typeof e.closest==`function`?e.closest(`[inert]`):k(e.parentNode))},A=function(e){var t,n=e==null||e.getAttribute==null||(t=e.getAttribute(`contenteditable`))==null?void 0:t.toLowerCase();return n===``||n===`true`||n===`plaintext-only`},j=function(e,t,n){if(k(e))return[];var r=Array.prototype.slice.apply(e.querySelectorAll(T));return t&&D.call(e,T)&&r.unshift(e),r=r.filter(n),r},M=function(e,t,n){for(var r=[],i=Array.from(e);i.length;){var a=i.shift();if(!k(a,!1)){if(a.tagName===`SLOT`){var o=a.assignedElements(),s=M(o.length?o:a.children,!0,n);n.flatten?r.push.apply(r,s):r.push({scopeParent:a,candidates:s})}else{D.call(a,T)&&n.filter(a)&&(t||!e.includes(a))&&r.push(a);var c=a.shadowRoot||typeof n.getShadowRoot==`function`&&n.getShadowRoot(a),l=!k(c,!1)&&(!n.shadowRootFilter||n.shadowRootFilter(a));if(c&&l){var u=M(c===!0?a.children:c.children,!0,n);n.flatten?r.push.apply(r,u):r.push({scopeParent:a,candidates:u})}else i.unshift.apply(i,a.children)}}}return r},N=function(e){return!isNaN(parseInt(e.getAttribute(`tabindex`),10))},P=function(e){if(!e)throw Error(`No node provided`);return e.tabIndex<0&&(/^(AUDIO|VIDEO|DETAILS)$/.test(e.tagName)||A(e))&&!N(e)?0:e.tabIndex},F=function(e,t){var n=P(e);return n<0&&t&&!N(e)?0:n},I=function(e,t){return e.tabIndex===t.tabIndex?e.documentOrder-t.documentOrder:e.tabIndex-t.tabIndex},L=function(e){return e.tagName===`INPUT`},ee=function(e){return L(e)&&e.type===`hidden`},R=function(e){return e.tagName===`DETAILS`&&Array.prototype.slice.apply(e.children).some(function(e){return e.tagName===`SUMMARY`})},te=function(e,t){for(var n=0;n<e.length;n++)if(e[n].checked&&e[n].form===t)return e[n]},z=function(e){if(!e.name)return!0;var t=e.form||O(e),n=function(e){return t.querySelectorAll(`input[type="radio"][name="`+e+`"]`)},r;if(typeof window<`u`&&window.CSS!==void 0&&typeof window.CSS.escape==`function`)r=n(window.CSS.escape(e.name));else try{r=n(e.name)}catch(e){return console.error(`Looks like you have a radio button with a name attribute containing invalid CSS selector characters and need the CSS.escape polyfill: %s`,e.message),!1}var i=te(r,e.form);return!i||i===e},B=function(e){return L(e)&&e.type===`radio`},V=function(e){return B(e)&&!z(e)},ne=function(e){var t=e.getBoundingClientRect(),n=t.width,r=t.height;return n===0&&r===0},re=function(e,t){var n=t.displayCheck,r=t.getShadowRoot;if(n===`full-native`&&`checkVisibility`in e)return!e.checkVisibility({checkOpacity:!1,opacityProperty:!1,contentVisibilityAuto:!0,visibilityProperty:!0,checkVisibilityCSS:!0});var i=getComputedStyle(e).visibility;if(i===`hidden`||i===`collapse`)return!0;var a=D.call(e,`details>summary:first-of-type`)?e.parentElement:e;if(D.call(a,`details:not([open]) *`))return!0;if(!n||n===`full`||n===`full-native`||n===`legacy-full`){if(typeof r==`function`){for(var o=e;e;){var s=e.parentElement,c=O(e);if(s&&!s.shadowRoot&&r(s)===!0)return ne(e);e=e.assignedSlot?e.assignedSlot:!s&&c!==e.ownerDocument?c.host:s}e=o}if(e.isConnected)return!e.getClientRects().length;if(n!==`legacy-full`)return!0}else if(n===`non-zero-area`)return ne(e);return!1},ie=function(e){if(/^(INPUT|BUTTON|SELECT|TEXTAREA)$/.test(e.tagName))for(var t=e.parentElement;t;){if(t.tagName===`FIELDSET`&&t.disabled){for(var n=0;n<t.children.length;n++){var r=t.children.item(n);if(r.tagName===`LEGEND`)return D.call(t,`fieldset[disabled] *`)?!0:!r.contains(e)}return!0}t=t.parentElement}return!1},H=function(e,t){return!(t.disabled||ee(t)||re(t,e)||R(t)||ie(t))},ae=function(e,t){return!(V(t)||P(t)<0||!H(e,t))},oe=function(e){var t=parseInt(e.getAttribute(`tabindex`),10);return!!(isNaN(t)||t>=0)},se=function(e){var t=[],n=[];return e.forEach(function(e,r){var i=!!e.scopeParent,a=i?e.scopeParent:e,o=F(a,i),s=i?se(e.candidates):a;o===0?i?t.push.apply(t,s):t.push(a):n.push({documentOrder:r,tabIndex:o,item:e,isScope:i,content:s})}),n.sort(I).reduce(function(e,t){return t.isScope?e.push.apply(e,t.content):e.push(t.content),e},[]).concat(t)},ce=function(e,t){return t||={},se(t.getShadowRoot?M([e],t.includeContainer,{filter:ae.bind(null,t),flatten:!1,getShadowRoot:t.getShadowRoot,shadowRootFilter:oe}):j(e,t.includeContainer,ae.bind(null,t)))},le=function(e,t){return t||={},t.getShadowRoot?M([e],t.includeContainer,{filter:H.bind(null,t),flatten:!0,getShadowRoot:t.getShadowRoot}):j(e,t.includeContainer,H.bind(null,t))},ue=function(e,t){if(t||={},!e)throw Error(`No node provided`);return D.call(e,T)!==!1&&ae(t,e)};function de(){let e=navigator.userAgentData;return e!=null&&e.platform?e.platform:navigator.platform}function fe(){let e=navigator.userAgentData;return e&&Array.isArray(e.brands)?e.brands.map(e=>{let{brand:t,version:n}=e;return t+`/`+n}).join(` `):navigator.userAgent}function pe(){return/apple/i.test(navigator.vendor)}function me(){let e=/android/i;return e.test(de())||e.test(fe())}function he(){return de().toLowerCase().startsWith(`mac`)&&!navigator.maxTouchPoints}function ge(){return fe().includes(`jsdom/`)}var _e=`data-floating-ui-focusable`,ve=`input:not([type='hidden']):not([disabled]),[contenteditable]:not([contenteditable='false']),textarea:not([disabled])`,ye=`ArrowLeft`,be=`ArrowRight`,xe=`ArrowUp`,Se=`ArrowDown`;function U(e){let t=e.activeElement;for(;((n=t)==null||(n=n.shadowRoot)==null?void 0:n.activeElement)!=null;){var n;t=t.shadowRoot.activeElement}return t}function W(e,t){if(!e||!t)return!1;let n=t.getRootNode==null?void 0:t.getRootNode();if(e.contains(t))return!0;if(n&&i(n)){let n=t;for(;n;){if(e===n)return!0;n=n.parentNode||n.host}}return!1}function G(e){return`composedPath`in e?e.composedPath()[0]:e.target}function Ce(e,t){if(t==null)return!1;if(`composedPath`in e)return e.composedPath().includes(t);let n=e;return n.target!=null&&t.contains(n.target)}function we(e){return e.matches(`html,body`)}function K(e){return e?.ownerDocument||document}function Te(e){return c(e)&&e.matches(ve)}function Ee(e){return e?e.getAttribute(`role`)===`combobox`&&Te(e):!1}function De(e){if(!e||ge())return!0;try{return e.matches(`:focus-visible`)}catch{return!0}}function Oe(e){return e?e.hasAttribute(_e)?e:e.querySelector(`[`+_e+`]`)||e:null}function ke(e,t,n){return n===void 0&&(n=!0),e.filter(e=>e.parentId===t&&(!n||e.context?.open)).flatMap(t=>[t,...ke(e,t.id,n)])}function Ae(e,t){let n,r=-1;function i(t,a){a>r&&(n=t,r=a),ke(e,t).forEach(e=>{i(e.id,a+1)})}return i(t,0),e.find(e=>e.id===n)}function je(e,t){let n=[],r=e.find(e=>e.id===t)?.parentId;for(;r;){let t=e.find(e=>e.id===r);r=t?.parentId,t&&(n=n.concat(t))}return n}function q(e){e.preventDefault(),e.stopPropagation()}function Me(e){return`nativeEvent`in e}function Ne(e){return e.mozInputSource===0&&e.isTrusted?!0:me()&&e.pointerType?e.type===`click`&&e.buttons===1:e.detail===0&&!e.pointerType}function Pe(e){return ge()?!1:!me()&&e.width===0&&e.height===0||me()&&e.width===1&&e.height===1&&e.pressure===0&&e.detail===0&&e.pointerType===`mouse`||e.width<1&&e.height<1&&e.pressure===0&&e.detail===0&&e.pointerType===`touch`}function Fe(e,t){let n=[`mouse`,`pen`];return t||n.push(``,void 0),n.includes(e)}var J=typeof document<`u`?w.useLayoutEffect:function(){},Ie={...w};function Y(e){let t=w.useRef(e);return J(()=>{t.current=e}),t}var Le=Ie.useInsertionEffect||(e=>e());function X(e){let t=w.useRef(()=>{});return Le(()=>{t.current=e}),w.useCallback(function(){var e=[...arguments];return t.current==null?void 0:t.current(...e)},[])}function Re(e,t,n){return Math.floor(e/t)!==n}function ze(e,t){return t<0||t>=e.current.length}function Be(e,t){return Z(e,{disabledIndices:t})}function Ve(e,t){return Z(e,{decrement:!0,startingIndex:e.current.length,disabledIndices:t})}function Z(e,t){let{startingIndex:n=-1,decrement:r=!1,disabledIndices:i,amount:a=1}=t===void 0?{}:t,o=n;do o+=r?-a:a;while(o>=0&&o<=e.current.length-1&&Ke(e,o,i));return o}function He(e,t){let{event:n,orientation:i,loop:a,rtl:o,cols:s,disabledIndices:c,minIndex:l,maxIndex:u,prevIndex:d,stopEvent:f=!1}=t,p=d;if(n.key===xe){if(f&&q(n),d===-1)p=u;else if(p=Z(e,{startingIndex:p,amount:s,decrement:!0,disabledIndices:c}),a&&(d-s<l||p<0)){let e=d%s,t=u%s,n=u-(t-e);p=t===e?u:t>e?n:n-s}ze(e,p)&&(p=d)}if(n.key===Se&&(f&&q(n),d===-1?p=l:(p=Z(e,{startingIndex:d,amount:s,disabledIndices:c}),a&&d+s>u&&(p=Z(e,{startingIndex:d%s-s,amount:s,disabledIndices:c}))),ze(e,p)&&(p=d)),i===`both`){let t=r(d/s);n.key===(o?ye:be)&&(f&&q(n),d%s===s-1?a&&(p=Z(e,{startingIndex:d-d%s-1,disabledIndices:c})):(p=Z(e,{startingIndex:d,disabledIndices:c}),a&&Re(p,s,t)&&(p=Z(e,{startingIndex:d-d%s-1,disabledIndices:c}))),Re(p,s,t)&&(p=d)),n.key===(o?be:ye)&&(f&&q(n),d%s===0?a&&(p=Z(e,{startingIndex:d+(s-d%s),decrement:!0,disabledIndices:c})):(p=Z(e,{startingIndex:d,decrement:!0,disabledIndices:c}),a&&Re(p,s,t)&&(p=Z(e,{startingIndex:d+(s-d%s),decrement:!0,disabledIndices:c}))),Re(p,s,t)&&(p=d));let i=r(u/s)===t;ze(e,p)&&(p=a&&i?n.key===(o?be:ye)?u:Z(e,{startingIndex:d-d%s-1,disabledIndices:c}):d)}return p}function Ue(e,t,n){let r=[],i=0;return e.forEach((e,a)=>{let{width:o,height:s}=e,c=!1;for(n&&(i=0);!c;){let e=[];for(let n=0;n<o;n++)for(let r=0;r<s;r++)e.push(i+n+r*t);i%t+o<=t&&e.every(e=>r[e]==null)?(e.forEach(e=>{r[e]=a}),c=!0):i++}}),[...r]}function We(e,t,n,r,i){if(e===-1)return-1;let a=n.indexOf(e),o=t[e];switch(i){case`tl`:return a;case`tr`:return o?a+o.width-1:a;case`bl`:return o?a+(o.height-1)*r:a;case`br`:return n.lastIndexOf(e)}}function Ge(e,t){return t.flatMap((t,n)=>e.includes(t)?[n]:[])}function Ke(e,t,n){if(typeof n==`function`)return n(t);if(n)return n.includes(t);let r=e.current[t];return r==null||r.hasAttribute(`disabled`)||r.getAttribute(`aria-disabled`)===`true`}var qe=()=>({getShadowRoot:!0,displayCheck:typeof ResizeObserver==`function`&&ResizeObserver.toString().includes(`[native code]`)?`full`:`none`});function Je(e,t){let n=ce(e,qe()),r=n.length;if(r===0)return;let i=U(K(e)),a=n.indexOf(i);return n[a===-1?t===1?0:r-1:a+t]}function Ye(e){return Je(K(e).body,1)||e}function Xe(e){return Je(K(e).body,-1)||e}function Ze(e,t){let n=t||e.currentTarget,r=e.relatedTarget;return!r||!W(n,r)}function Qe(e){ce(e,qe()).forEach(e=>{e.dataset.tabindex=e.getAttribute(`tabindex`)||``,e.setAttribute(`tabindex`,`-1`)})}function $e(e){e.querySelectorAll(`[data-tabindex]`).forEach(e=>{let t=e.dataset.tabindex;delete e.dataset.tabindex,t?e.setAttribute(`tabindex`,t):e.removeAttribute(`tabindex`)})}var Q=o(),et=e(n(),1);function tt(e){let t=w.useRef(void 0),n=w.useCallback(t=>{let n=e.map(e=>{if(e!=null){if(typeof e==`function`){let n=e,r=n(t);return typeof r==`function`?r:()=>{n(null)}}return e.current=t,()=>{e.current=null}}});return()=>{n.forEach(e=>e?.())}},e);return w.useMemo(()=>e.every(e=>e==null)?null:e=>{t.current&&=(t.current(),void 0),e!=null&&(t.current=n(e))},e)}var nt=`data-floating-ui-focusable`,rt=`active`,it=`selected`,at=`ArrowLeft`,ot=`ArrowRight`,st=`ArrowUp`,ct=`ArrowDown`,lt=[at,ot],ut=[st,ct];[...lt,...ut];var dt={...w},ft=!1,pt=0,mt=()=>`floating-ui-`+Math.random().toString(36).slice(2,6)+pt++;function ht(){let[e,t]=w.useState(()=>ft?mt():void 0);return J(()=>{e??t(mt())},[]),w.useEffect(()=>{ft=!0},[]),e}var gt=dt.useId||ht;function _t(){let e=new Map;return{emit(t,n){var r;(r=e.get(t))==null||r.forEach(e=>e(n))},on(t,n){e.has(t)||e.set(t,new Set),e.get(t).add(n)},off(t,n){var r;(r=e.get(t))==null||r.delete(n)}}}var vt=w.createContext(null),yt=w.createContext(null),bt=()=>w.useContext(vt)?.id||null,xt=()=>w.useContext(yt);function St(e){return`data-floating-ui-`+e}function $(e){e.current!==-1&&(clearTimeout(e.current),e.current=-1)}var Ct=St(`safe-polygon`);function wt(e,t,n){if(n&&!Fe(n))return 0;if(typeof e==`number`)return e;if(typeof e==`function`){let n=e();return typeof n==`number`?n:n?.[t]}return e?.[t]}function Tt(e){return typeof e==`function`?e():e}function Et(e,t){t===void 0&&(t={});let{open:n,onOpenChange:r,dataRef:i,events:a,elements:o}=e,{enabled:c=!0,delay:l=0,handleClose:u=null,mouseOnly:d=!1,restMs:f=0,move:p=!0}=t,m=xt(),h=bt(),g=Y(u),_=Y(l),v=Y(n),y=Y(f),b=w.useRef(),x=w.useRef(-1),S=w.useRef(),C=w.useRef(-1),T=w.useRef(!0),E=w.useRef(!1),D=w.useRef(()=>{}),O=w.useRef(!1),k=X(()=>{let e=i.current.openEvent?.type;return e?.includes(`mouse`)&&e!==`mousedown`});w.useEffect(()=>{if(!c)return;function e(e){let{open:t}=e;t||($(x),$(C),T.current=!0,O.current=!1)}return a.on(`openchange`,e),()=>{a.off(`openchange`,e)}},[c,a]),w.useEffect(()=>{if(!c||!g.current||!n)return;function e(e){k()&&r(!1,e,`hover`)}let t=K(o.floating).documentElement;return t.addEventListener(`mouseleave`,e),()=>{t.removeEventListener(`mouseleave`,e)}},[o.floating,n,r,c,g,k]);let A=w.useCallback(function(e,t,n){t===void 0&&(t=!0),n===void 0&&(n=`hover`);let i=wt(_.current,`close`,b.current);i&&!S.current?($(x),x.current=window.setTimeout(()=>r(!1,e,n),i)):t&&($(x),r(!1,e,n))},[_,r]),j=X(()=>{D.current(),S.current=void 0}),M=X(()=>{if(E.current){let e=K(o.floating).body;e.style.pointerEvents=``,e.removeAttribute(Ct),E.current=!1}}),N=X(()=>i.current.openEvent?[`click`,`mousedown`].includes(i.current.openEvent.type):!1);w.useEffect(()=>{if(!c)return;function e(e){if($(x),T.current=!1,d&&!Fe(b.current)||Tt(y.current)>0&&!wt(_.current,`open`))return;let t=wt(_.current,`open`,b.current);t?x.current=window.setTimeout(()=>{v.current||r(!0,e,`hover`)},t):n||r(!0,e,`hover`)}function t(e){if(N()){M();return}D.current();let t=K(o.floating);if($(C),O.current=!1,g.current&&i.current.floatingContext){n||$(x),S.current=g.current({...i.current.floatingContext,tree:m,x:e.clientX,y:e.clientY,onClose(){M(),j(),N()||A(e,!0,`safe-polygon`)}});let r=S.current;t.addEventListener(`mousemove`,r),D.current=()=>{t.removeEventListener(`mousemove`,r)}}else b.current===`touch`&&W(o.floating,e.relatedTarget)||A(e)}function a(e){N()||i.current.floatingContext&&(g.current==null||g.current({...i.current.floatingContext,tree:m,x:e.clientX,y:e.clientY,onClose(){M(),j(),N()||A(e)}})(e))}function l(){$(x)}function u(e){N()||A(e,!1)}if(s(o.domReference)){let r=o.domReference,i=o.floating;return n&&r.addEventListener(`mouseleave`,a),p&&r.addEventListener(`mousemove`,e,{once:!0}),r.addEventListener(`mouseenter`,e),r.addEventListener(`mouseleave`,t),i&&(i.addEventListener(`mouseleave`,a),i.addEventListener(`mouseenter`,l),i.addEventListener(`mouseleave`,u)),()=>{n&&r.removeEventListener(`mouseleave`,a),p&&r.removeEventListener(`mousemove`,e),r.removeEventListener(`mouseenter`,e),r.removeEventListener(`mouseleave`,t),i&&(i.removeEventListener(`mouseleave`,a),i.removeEventListener(`mouseenter`,l),i.removeEventListener(`mouseleave`,u))}}},[o,c,e,d,p,A,j,M,r,n,v,m,_,g,i,N,y]),J(()=>{var e;if(c&&n&&(e=g.current)!=null&&(e=e.__options)!=null&&e.blockPointerEvents&&k()){E.current=!0;let e=o.floating;if(s(o.domReference)&&e){var t;let n=K(o.floating).body;n.setAttribute(Ct,``);let r=o.domReference,i=m==null||(t=m.nodesRef.current.find(e=>e.id===h))==null||(t=t.context)==null?void 0:t.elements.floating;return i&&(i.style.pointerEvents=``),n.style.pointerEvents=`none`,r.style.pointerEvents=`auto`,e.style.pointerEvents=`auto`,()=>{n.style.pointerEvents=``,r.style.pointerEvents=``,e.style.pointerEvents=``}}}},[c,n,h,o,m,g,k]),J(()=>{n||(b.current=void 0,O.current=!1,j(),M())},[n,j,M]),w.useEffect(()=>()=>{j(),$(x),$(C),M()},[c,o.domReference,j,M]);let P=w.useMemo(()=>{function e(e){b.current=e.pointerType}return{onPointerDown:e,onPointerEnter:e,onMouseMove(e){let{nativeEvent:t}=e;function i(){!T.current&&!v.current&&r(!0,t,`hover`)}d&&!Fe(b.current)||n||Tt(y.current)===0||O.current&&e.movementX**2+e.movementY**2<2||($(C),b.current===`touch`?i():(O.current=!0,C.current=window.setTimeout(i,Tt(y.current))))}}},[d,r,n,v,y]);return w.useMemo(()=>c?{reference:P}:{},[c,P])}var Dt=w.createContext({hasProvider:!1,timeoutMs:0,delayRef:{current:0},initialDelayRef:{current:0},timeoutIdRef:{current:-1},currentIdRef:{current:null},currentContextRef:{current:null}});function Ot(e){let{children:t,delay:n,timeoutMs:r=0}=e,i=w.useRef(n),a=w.useRef(n),o=w.useRef(null),s=w.useRef(null),c=w.useRef(-1);return(0,Q.jsx)(Dt.Provider,{value:w.useMemo(()=>({hasProvider:!0,delayRef:i,initialDelayRef:a,currentIdRef:o,timeoutMs:r,currentContextRef:s,timeoutIdRef:c}),[r]),children:t})}function kt(e,t){t===void 0&&(t={});let{open:n,onOpenChange:r,floatingId:i}=e,{enabled:a=!0}=t,{currentIdRef:o,delayRef:s,timeoutMs:c,initialDelayRef:l,currentContextRef:u,hasProvider:d,timeoutIdRef:f}=w.useContext(Dt),[p,m]=w.useState(!1);return J(()=>{function e(){var e;m(!1),(e=u.current)==null||e.setIsInstantPhase(!1),o.current=null,u.current=null,s.current=l.current}if(a&&o.current&&!n&&o.current===i){if(m(!1),c)return f.current=window.setTimeout(e,c),()=>{clearTimeout(f.current)};e()}},[a,n,i,o,s,c,l,u,f]),J(()=>{if(!a||!n)return;let e=u.current,t=o.current;u.current={onOpenChange:r,setIsInstantPhase:m},o.current=i,s.current={open:0,close:wt(l.current,`close`)},t!==null&&t!==i?($(f),m(!0),e?.setIsInstantPhase(!0),e?.onOpenChange(!1)):(m(!1),e?.setIsInstantPhase(!1))},[a,n,i,r,o,s,c,l,u,f]),J(()=>()=>{u.current=null},[u]),w.useMemo(()=>({hasProvider:d,delayRef:s,isInstantPhase:p}),[d,s,p])}var At=0;function jt(e,t){t===void 0&&(t={});let{preventScroll:n=!1,cancelPrevious:r=!0,sync:i=!1}=t;r&&cancelAnimationFrame(At);let a=()=>e?.focus({preventScroll:n});i?a():At=requestAnimationFrame(a)}function Mt(e){return e?.ownerDocument||document}var Nt={inert:new WeakMap,"aria-hidden":new WeakMap,none:new WeakMap};function Pt(e){return e===`inert`?Nt.inert:e===`aria-hidden`?Nt[`aria-hidden`]:Nt.none}var Ft=new WeakSet,It={},Lt=0,Rt=()=>typeof HTMLElement<`u`&&`inert`in HTMLElement.prototype;function zt(e){return e?i(e)?e.host:zt(e.parentNode):null}var Bt=(e,t)=>t.map(t=>{if(e.contains(t))return t;let n=zt(t);return e.contains(n)?n:null}).filter(e=>e!=null);function Vt(e,t,n,r){let i=`data-floating-ui-inert`,a=r?`inert`:n?`aria-hidden`:null,o=Bt(t,e),s=new Set,c=new Set(o),u=[];It[i]||(It[i]=new WeakMap);let d=It[i];o.forEach(f),p(t),s.clear();function f(e){e&&!s.has(e)&&(s.add(e),e.parentNode&&f(e.parentNode))}function p(e){e&&!c.has(e)&&[].forEach.call(e.children,e=>{if(l(e)!==`script`){if(s.has(e))p(e);else{let t=a?e.getAttribute(a):null,n=t!==null&&t!==`false`,r=Pt(a),o=(r.get(e)||0)+1,s=(d.get(e)||0)+1;r.set(e,o),d.set(e,s),u.push(e),o===1&&n&&Ft.add(e),s===1&&e.setAttribute(i,``),!n&&a&&e.setAttribute(a,a===`inert`?``:`true`)}}})}return Lt++,()=>{u.forEach(e=>{let t=Pt(a),n=(t.get(e)||0)-1,r=(d.get(e)||0)-1;t.set(e,n),d.set(e,r),n||(!Ft.has(e)&&a&&e.removeAttribute(a),Ft.delete(e)),r||e.removeAttribute(i)}),Lt--,Lt||(Nt.inert=new WeakMap,Nt[`aria-hidden`]=new WeakMap,Nt.none=new WeakMap,Ft=new WeakSet,It={})}}function Ht(e,t,n){t===void 0&&(t=!1),n===void 0&&(n=!1);let r=Mt(e[0]).body;return Vt(e.concat(Array.from(r.querySelectorAll(`[aria-live],[role="status"],output`))),r,t,n)}var Ut={border:0,clip:`rect(0 0 0 0)`,height:`1px`,margin:`-1px`,overflow:`hidden`,padding:0,position:`fixed`,whiteSpace:`nowrap`,width:`1px`,top:0,left:0},Wt=w.forwardRef(function(e,t){let[n,r]=w.useState();J(()=>{pe()&&r(`button`)},[]);let i={ref:t,tabIndex:0,role:n,"aria-hidden":!n||void 0,[St(`focus-guard`)]:``,style:Ut};return(0,Q.jsx)(`span`,{...e,...i})}),Gt={clipPath:`inset(50%)`,position:`fixed`,top:0,left:0},Kt=w.createContext(null),qt=St(`portal`);function Jt(e){e===void 0&&(e={});let{id:t,root:n}=e,r=gt(),i=Xt(),[a,o]=w.useState(null),s=w.useRef(null);return J(()=>()=>{a?.remove(),queueMicrotask(()=>{s.current=null})},[a]),J(()=>{if(!r||s.current)return;let e=t?document.getElementById(t):null;if(!e)return;let n=document.createElement(`div`);n.id=r,n.setAttribute(qt,``),e.appendChild(n),s.current=n,o(n)},[t,r]),J(()=>{if(n===null||!r||s.current)return;let e=n||i?.portalNode;e&&!C(e)&&(e=e.current),e||=document.body;let a=null;t&&(a=document.createElement(`div`),a.id=t,e.appendChild(a));let c=document.createElement(`div`);c.id=r,c.setAttribute(qt,``),e=a||e,e.appendChild(c),s.current=c,o(c)},[t,n,r,i]),a}function Yt(e){let{children:t,id:n,root:r,preserveTabOrder:i=!0}=e,a=Jt({id:n,root:r}),[o,s]=w.useState(null),c=w.useRef(null),l=w.useRef(null),u=w.useRef(null),d=w.useRef(null),f=o?.modal,p=o?.open,m=!!o&&!o.modal&&o.open&&i&&!!(r||a);return w.useEffect(()=>{if(!a||!i||f)return;function e(e){a&&Ze(e)&&(e.type===`focusin`?$e:Qe)(a)}return a.addEventListener(`focusin`,e,!0),a.addEventListener(`focusout`,e,!0),()=>{a.removeEventListener(`focusin`,e,!0),a.removeEventListener(`focusout`,e,!0)}},[a,i,f]),w.useEffect(()=>{a&&(p||$e(a))},[p,a]),(0,Q.jsxs)(Kt.Provider,{value:w.useMemo(()=>({preserveTabOrder:i,beforeOutsideRef:c,afterOutsideRef:l,beforeInsideRef:u,afterInsideRef:d,portalNode:a,setFocusManagerState:s}),[i,a]),children:[m&&a&&(0,Q.jsx)(Wt,{"data-type":`outside`,ref:c,onFocus:e=>{if(Ze(e,a)){var t;(t=u.current)==null||t.focus()}else Xe(o?o.domReference:null)?.focus()}}),m&&a&&(0,Q.jsx)(`span`,{"aria-owns":a.id,style:Gt}),a&&et.createPortal(t,a),m&&a&&(0,Q.jsx)(Wt,{"data-type":`outside`,ref:l,onFocus:e=>{if(Ze(e,a)){var t;(t=d.current)==null||t.focus()}else Ye(o?o.domReference:null)?.focus(),o!=null&&o.closeOnFocusOut&&o?.onOpenChange(!1,e.nativeEvent,`focus-out`)}})]})}var Xt=()=>w.useContext(Kt);function Zt(e){return w.useMemo(()=>t=>{e.forEach(e=>{e&&(e.current=t)})},e)}var Qt=20,$t=[];function en(){$t=$t.filter(e=>e.deref()?.isConnected)}function tn(e){en(),e&&l(e)!==`body`&&($t.push(new WeakRef(e)),$t.length>Qt&&($t=$t.slice(-20)))}function nn(){return en(),$t[$t.length-1]?.deref()}function rn(e){let t=qe();return ue(e,t)?e:ce(e,t)[0]||e}function an(e,t){var n;if(!t.current.includes(`floating`)&&!((n=e.getAttribute(`role`))!=null&&n.includes(`dialog`)))return;let r=qe(),i=le(e,r).filter(e=>{let t=e.getAttribute(`data-tabindex`)||``;return ue(e,r)||e.hasAttribute(`data-tabindex`)&&!t.startsWith(`-`)}),a=e.getAttribute(`tabindex`);t.current.includes(`floating`)||i.length===0?a!==`0`&&e.setAttribute(`tabindex`,`0`):(a!==`-1`||e.hasAttribute(`data-tabindex`)&&e.getAttribute(`data-tabindex`)!==`-1`)&&(e.setAttribute(`tabindex`,`-1`),e.setAttribute(`data-tabindex`,`-1`))}var on=w.forwardRef(function(e,t){return(0,Q.jsx)(`button`,{...e,type:`button`,ref:t,tabIndex:-1,style:Ut})});function sn(e){let{context:t,children:n,disabled:r=!1,order:i=[`content`],guards:a=!0,initialFocus:o=0,returnFocus:s=!0,restoreFocus:l=!1,modal:u=!0,visuallyHiddenDismiss:d=!1,closeOnFocusOut:f=!0,outsideElementsInert:p=!1,getInsideElements:m=()=>[]}=e,{open:h,onOpenChange:g,events:_,dataRef:v,elements:{domReference:y,floating:b}}=t,x=X(()=>v.current.floatingContext?.nodeId),S=X(m),C=typeof o==`number`&&o<0,T=Ee(y)&&C,E=Rt(),D=!E||a,O=!D||E&&p,k=Y(i),A=Y(o),j=Y(s),M=xt(),N=Xt(),P=w.useRef(null),F=w.useRef(null),I=w.useRef(!1),L=w.useRef(!1),ee=w.useRef(-1),R=w.useRef(-1),te=N!=null,z=Oe(b),B=X(function(e){return e===void 0&&(e=z),e?ce(e,qe()):[]}),V=X(e=>{let t=B(e);return k.current.map(e=>y&&e===`reference`?y:z&&e===`floating`?z:t).filter(Boolean).flat()});w.useEffect(()=>{if(r||!u)return;function e(e){if(e.key===`Tab`){W(z,U(K(z)))&&B().length===0&&!T&&q(e);let t=V(),n=G(e);k.current[0]===`reference`&&n===y&&(q(e),e.shiftKey?jt(t[t.length-1]):jt(t[1])),k.current[1]===`floating`&&n===z&&e.shiftKey&&(q(e),jt(t[0]))}}let t=K(z);return t.addEventListener(`keydown`,e),()=>{t.removeEventListener(`keydown`,e)}},[r,y,z,u,k,T,B,V]),w.useEffect(()=>{if(r||!b)return;function e(e){let t=G(e),n=B().indexOf(t);n!==-1&&(ee.current=n)}return b.addEventListener(`focusin`,e),()=>{b.removeEventListener(`focusin`,e)}},[r,b,B]),w.useEffect(()=>{if(r||!f)return;function e(){L.current=!0,setTimeout(()=>{L.current=!1})}function t(e){let t=e.relatedTarget,n=e.currentTarget,r=G(e);queueMicrotask(()=>{let i=x(),a=!(W(y,t)||W(b,t)||W(t,b)||W(N?.portalNode,t)||t!=null&&t.hasAttribute(St(`focus-guard`))||M&&(ke(M.nodesRef.current,i).find(e=>W(e.context?.elements.floating,t)||W(e.context?.elements.domReference,t))||je(M.nodesRef.current,i).find(e=>[e.context?.elements.floating,Oe(e.context?.elements.floating)].includes(t)||e.context?.elements.domReference===t)));if(n===y&&z&&an(z,k),l&&n!==y&&!(r!=null&&r.isConnected)&&U(K(z))===K(z).body){c(z)&&z.focus();let e=ee.current,t=B(),n=t[e]||t[t.length-1]||z;c(n)&&n.focus()}v.current.insideReactTree?v.current.insideReactTree=!1:(T||!u)&&t&&a&&!L.current&&t!==nn()&&(I.current=!0,g(!1,e,`focus-out`))})}let n=!(M||!N);function i(){$(R),v.current.insideReactTree=!0,R.current=window.setTimeout(()=>{v.current.insideReactTree=!1})}if(b&&c(y))return y.addEventListener(`focusout`,t),y.addEventListener(`pointerdown`,e),b.addEventListener(`focusout`,t),n&&b.addEventListener(`focusout`,i,!0),()=>{y.removeEventListener(`focusout`,t),y.removeEventListener(`pointerdown`,e),b.removeEventListener(`focusout`,t),n&&b.removeEventListener(`focusout`,i,!0)}},[r,y,b,z,u,M,N,g,f,l,B,T,x,k,v]);let ne=w.useRef(null),re=w.useRef(null),ie=Zt([ne,N?.beforeInsideRef]),H=Zt([re,N?.afterInsideRef]);w.useEffect(()=>{var e,t;if(r||!b)return;let n=Array.from((N==null||(e=N.portalNode)==null?void 0:e.querySelectorAll(`[`+St(`portal`)+`]`))||[]),i=(t=(M?je(M.nodesRef.current,x()):[]).find(e=>Ee(e.context?.elements.domReference||null)))==null||(t=t.context)==null?void 0:t.elements.domReference,a=[b,i,...n,...S(),P.current,F.current,ne.current,re.current,N?.beforeOutsideRef.current,N?.afterOutsideRef.current,k.current.includes(`reference`)||T?y:null].filter(e=>e!=null),o=u||T?Ht(a,!O,O):Ht(a);return()=>{o()}},[r,y,b,u,k,N,T,D,O,M,x,S]),J(()=>{if(r||!c(z))return;let e=U(K(z));queueMicrotask(()=>{let t=V(z),n=A.current,r=(typeof n==`number`?t[n]:n.current)||z,i=W(z,e);!C&&!i&&h&&jt(r,{preventScroll:r===z})})},[r,h,z,C,V,A]),J(()=>{if(r||!z)return;let e=K(z);tn(U(e));function t(e){let{reason:t,event:n,nested:r}=e;if([`hover`,`safe-polygon`].includes(t)&&n.type===`mouseleave`&&(I.current=!0),t===`outside-press`){if(r)I.current=!1;else if(Ne(n)||Pe(n))I.current=!1;else{let e=!1;document.createElement(`div`).focus({get preventScroll(){return e=!0,!1}}),e?I.current=!1:I.current=!0}}}_.on(`openchange`,t);let n=e.createElement(`span`);n.setAttribute(`tabindex`,`-1`),n.setAttribute(`aria-hidden`,`true`),Object.assign(n.style,Ut),te&&y&&y.insertAdjacentElement(`afterend`,n);function i(){if(typeof j.current==`boolean`){let e=y||nn();return e&&e.isConnected?e:n}return j.current.current||n}return()=>{_.off(`openchange`,t);let r=U(e),a=W(b,r)||M&&ke(M.nodesRef.current,x(),!1).some(e=>W(e.context?.elements.floating,r)),o=i();queueMicrotask(()=>{let t=rn(o);j.current&&!I.current&&c(t)&&(t===r||r===e.body||a)&&t.focus({preventScroll:!0}),n.remove()})}},[r,b,z,j,v,_,M,te,y,x]),w.useEffect(()=>(queueMicrotask(()=>{I.current=!1}),()=>{queueMicrotask(en)}),[r]),J(()=>{if(!r&&N)return N.setFocusManagerState({modal:u,closeOnFocusOut:f,open:h,onOpenChange:g,domReference:y}),()=>{N.setFocusManagerState(null)}},[r,N,u,h,g,f,y]),J(()=>{r||z&&an(z,k)},[r,z,k]);function ae(e){return r||!d||!u?null:(0,Q.jsx)(on,{ref:e===`start`?P:F,onClick:e=>g(!1,e.nativeEvent),children:typeof d==`string`?d:`Dismiss`})}let oe=!r&&D&&(!u||!T)&&(te||u);return(0,Q.jsxs)(Q.Fragment,{children:[oe&&(0,Q.jsx)(Wt,{"data-type":`inside`,ref:ie,onFocus:e=>{if(u){let e=V();jt(i[0]===`reference`?e[0]:e[e.length-1])}else if(N!=null&&N.preserveTabOrder&&N.portalNode){if(I.current=!1,Ze(e,N.portalNode))Ye(y)?.focus();else{var t;(t=N.beforeOutsideRef.current)==null||t.focus()}}}}),!T&&ae(`start`),n,ae(`end`),oe&&(0,Q.jsx)(Wt,{"data-type":`inside`,ref:H,onFocus:e=>{if(u)jt(V()[0]);else if(N!=null&&N.preserveTabOrder&&N.portalNode){if(f&&(I.current=!0),Ze(e,N.portalNode))Xe(y)?.focus();else{var t;(t=N.afterOutsideRef.current)==null||t.focus()}}}})]})}function cn(e){return c(e.target)&&e.target.tagName===`BUTTON`}function ln(e){return c(e.target)&&e.target.tagName===`A`}function un(e){return Te(e)}function dn(e,t){t===void 0&&(t={});let{open:n,onOpenChange:r,dataRef:i,elements:{domReference:a}}=e,{enabled:o=!0,event:s=`click`,toggle:c=!0,ignoreMouse:l=!1,keyboardHandlers:u=!0,stickIfOpen:d=!0}=t,f=w.useRef(),p=w.useRef(!1),m=w.useMemo(()=>({onPointerDown(e){f.current=e.pointerType},onMouseDown(e){let t=f.current;e.button===0&&s!==`click`&&(Fe(t,!0)&&l||(n&&c&&(!(i.current.openEvent&&d)||i.current.openEvent.type===`mousedown`)?r(!1,e.nativeEvent,`click`):(e.preventDefault(),r(!0,e.nativeEvent,`click`))))},onClick(e){let t=f.current;s===`mousedown`&&f.current?f.current=void 0:Fe(t,!0)&&l||(n&&c&&(!(i.current.openEvent&&d)||i.current.openEvent.type===`click`)?r(!1,e.nativeEvent,`click`):r(!0,e.nativeEvent,`click`))},onKeyDown(e){f.current=void 0,e.defaultPrevented||!u||cn(e)||(e.key===` `&&!un(a)&&(e.preventDefault(),p.current=!0),ln(e)||e.key===`Enter`&&r(!(n&&c),e.nativeEvent,`click`))},onKeyUp(e){e.defaultPrevented||!u||cn(e)||un(a)||e.key===` `&&p.current&&(p.current=!1,r(!(n&&c),e.nativeEvent,`click`))}}),[i,a,s,l,u,r,n,d,c]);return w.useMemo(()=>o?{reference:m}:{},[o,m])}var fn={pointerdown:`onPointerDown`,mousedown:`onMouseDown`,click:`onClick`},pn={pointerdown:`onPointerDownCapture`,mousedown:`onMouseDownCapture`,click:`onClickCapture`},mn=e=>({escapeKey:typeof e==`boolean`?e:e?.escapeKey??!1,outsidePress:typeof e==`boolean`?e:e?.outsidePress??!0});function hn(e,t){t===void 0&&(t={});let{open:n,onOpenChange:r,elements:i,dataRef:a}=e,{enabled:o=!0,escapeKey:l=!0,outsidePress:p=!0,outsidePressEvent:h=`pointerdown`,referencePress:g=!1,referencePressEvent:_=`pointerdown`,ancestorScroll:y=!1,bubbles:b,capture:x}=t,S=xt(),C=X(typeof p==`function`?p:()=>!1),T=typeof p==`function`?C:p,E=w.useRef(!1),{escapeKey:D,outsidePress:O}=mn(b),{escapeKey:k,outsidePress:A}=mn(x),j=w.useRef(!1),M=X(e=>{if(!n||!o||!l||e.key!==`Escape`||j.current)return;let t=a.current.floatingContext?.nodeId,i=S?ke(S.nodesRef.current,t):[];if(!D&&(e.stopPropagation(),i.length>0)){let e=!0;if(i.forEach(t=>{var n;(n=t.context)!=null&&n.open&&!t.context.dataRef.current.__escapeKeyBubbles&&(e=!1)}),!e)return}r(!1,Me(e)?e.nativeEvent:e,`escape-key`)}),N=X(e=>{var t;let n=()=>{var t;M(e),(t=G(e))==null||t.removeEventListener(`keydown`,n)};(t=G(e))==null||t.addEventListener(`keydown`,n)}),P=X(e=>{let t=a.current.insideReactTree;a.current.insideReactTree=!1;let n=E.current;if(E.current=!1,h===`click`&&n||t||typeof T==`function`&&!T(e))return;let o=G(e),l=`[`+St(`inert`)+`]`,u=K(i.floating).querySelectorAll(l),p=s(o)?o:null;for(;p&&!f(p);){let e=d(p);if(f(e)||!s(e))break;p=e}if(u.length&&s(o)&&!we(o)&&!W(o,i.floating)&&Array.from(u).every(e=>!W(p,e)))return;if(c(o)&&L){let t=f(o),n=v(o),r=/auto|scroll/,i=t||r.test(n.overflowX),a=t||r.test(n.overflowY),s=i&&o.clientWidth>0&&o.scrollWidth>o.clientWidth,c=a&&o.clientHeight>0&&o.scrollHeight>o.clientHeight,l=n.direction===`rtl`,u=c&&(l?e.offsetX<=o.offsetWidth-o.clientWidth:e.offsetX>o.clientWidth),d=s&&e.offsetY>o.clientHeight;if(u||d)return}let m=a.current.floatingContext?.nodeId,g=S&&ke(S.nodesRef.current,m).some(t=>Ce(e,t.context?.elements.floating));if(Ce(e,i.floating)||Ce(e,i.domReference)||g)return;let _=S?ke(S.nodesRef.current,m):[];if(_.length>0){let e=!0;if(_.forEach(t=>{var n;(n=t.context)!=null&&n.open&&!t.context.dataRef.current.__outsidePressBubbles&&(e=!1)}),!e)return}r(!1,e,`outside-press`)}),F=X(e=>{var t;let n=()=>{var t;P(e),(t=G(e))==null||t.removeEventListener(h,n)};(t=G(e))==null||t.addEventListener(h,n)});w.useEffect(()=>{if(!n||!o)return;a.current.__escapeKeyBubbles=D,a.current.__outsidePressBubbles=O;let e=-1;function t(e){r(!1,e,`ancestor-scroll`)}function c(){window.clearTimeout(e),j.current=!0}function d(){e=window.setTimeout(()=>{j.current=!1},m()?5:0)}let f=K(i.floating);l&&(f.addEventListener(`keydown`,k?N:M,k),f.addEventListener(`compositionstart`,c),f.addEventListener(`compositionend`,d)),T&&f.addEventListener(h,A?F:P,A);let p=[];return y&&(s(i.domReference)&&(p=u(i.domReference)),s(i.floating)&&(p=p.concat(u(i.floating))),!s(i.reference)&&i.reference&&i.reference.contextElement&&(p=p.concat(u(i.reference.contextElement)))),p=p.filter(e=>e!==f.defaultView?.visualViewport),p.forEach(e=>{e.addEventListener(`scroll`,t)}),()=>{l&&(f.removeEventListener(`keydown`,k?N:M,k),f.removeEventListener(`compositionstart`,c),f.removeEventListener(`compositionend`,d)),T&&f.removeEventListener(h,A?F:P,A),p.forEach(e=>{e.removeEventListener(`scroll`,t)}),window.clearTimeout(e)}},[a,i,l,T,h,n,r,y,o,D,O,M,k,N,P,A,F]),w.useEffect(()=>{a.current.insideReactTree=!1},[a,T,h]);let I=w.useMemo(()=>({onKeyDown:M,...g&&{[fn[_]]:e=>{r(!1,e.nativeEvent,`reference-press`)},..._!==`click`&&{onClick(e){r(!1,e.nativeEvent,`reference-press`)}}}}),[M,r,g,_]),L=w.useMemo(()=>{function e(e){e.button===0&&(E.current=!0)}return{onKeyDown:M,onMouseDown:e,onMouseUp:e,[pn[h]]:()=>{a.current.insideReactTree=!0}}},[M,h,a]);return w.useMemo(()=>o?{reference:I,floating:L}:{},[o,I,L])}function gn(e){let{open:t=!1,onOpenChange:n,elements:r}=e,i=gt(),a=w.useRef({}),[o]=w.useState(()=>_t()),s=bt()!=null,[c,l]=w.useState(r.reference),u=X((e,t,r)=>{a.current.openEvent=e?t:void 0,o.emit(`openchange`,{open:e,event:t,reason:r,nested:s}),n?.(e,t,r)}),d=w.useMemo(()=>({setPositionReference:l}),[]),f=w.useMemo(()=>({reference:c||r.reference||null,floating:r.floating||null,domReference:r.reference}),[c,r.reference,r.floating]);return w.useMemo(()=>({dataRef:a,open:t,onOpenChange:u,elements:f,events:o,floatingId:i,refs:d}),[t,u,f,o,i,d])}function _n(e){let{elements:t,...n}=e===void 0?{}:e,{nodeId:r}=n,i=gn({...n,elements:{reference:t?.reference??null,floating:t?.floating??null}}),a=n.rootContext||i,o=a.elements,[c,l]=w.useState(null),[u,d]=w.useState(null),f=o?.domReference||c,p=w.useRef(null),m=xt();J(()=>{f&&(p.current=f)},[f]);let h=S({...n,elements:{...o,...u&&{reference:u}}}),g=w.useCallback(e=>{let t=s(e)?{getBoundingClientRect:()=>e.getBoundingClientRect(),getClientRects:()=>e.getClientRects(),contextElement:e}:e;d(t),h.refs.setReference(t)},[h.refs]),_=w.useCallback(e=>{(s(e)||e===null)&&(p.current=e,l(e)),(s(h.refs.reference.current)||h.refs.reference.current===null||e!==null&&!s(e))&&h.refs.setReference(e)},[h.refs]),v=w.useMemo(()=>({...h.refs,setReference:_,setPositionReference:g,domReference:p}),[h.refs,_,g]),y=w.useMemo(()=>({...h.elements,domReference:f}),[h.elements,f]),b=w.useMemo(()=>({...h,...a,refs:v,elements:y,nodeId:r}),[h,v,y,r,a]);return J(()=>{a.dataRef.current.floatingContext=b;let e=m?.nodesRef.current.find(e=>e.id===r);e&&(e.context=b)}),w.useMemo(()=>({...h,context:b,refs:v,elements:y}),[h,v,y,b])}function vn(){return he()&&pe()}function yn(e,t){t===void 0&&(t={});let{open:n,onOpenChange:r,events:i,dataRef:o,elements:l}=e,{enabled:u=!0,visibleOnly:d=!0}=t,f=w.useRef(!1),p=w.useRef(-1),m=w.useRef(!0);w.useEffect(()=>{if(!u)return;let e=a(l.domReference);function t(){!n&&c(l.domReference)&&l.domReference===U(K(l.domReference))&&(f.current=!0)}function r(){m.current=!0}function i(){m.current=!1}return e.addEventListener(`blur`,t),vn()&&(e.addEventListener(`keydown`,r,!0),e.addEventListener(`pointerdown`,i,!0)),()=>{e.removeEventListener(`blur`,t),vn()&&(e.removeEventListener(`keydown`,r,!0),e.removeEventListener(`pointerdown`,i,!0))}},[l.domReference,n,u]),w.useEffect(()=>{if(!u)return;function e(e){let{reason:t}=e;(t===`reference-press`||t===`escape-key`)&&(f.current=!0)}return i.on(`openchange`,e),()=>{i.off(`openchange`,e)}},[i,u]),w.useEffect(()=>()=>{$(p)},[]);let h=w.useMemo(()=>({onMouseLeave(){f.current=!1},onFocus(e){if(f.current)return;let t=G(e.nativeEvent);if(d&&s(t)){if(vn()&&!e.relatedTarget){if(!m.current&&!Te(t))return}else if(!De(t))return}r(!0,e.nativeEvent,`focus`)},onBlur(e){f.current=!1;let t=e.relatedTarget,n=e.nativeEvent,i=s(t)&&t.hasAttribute(St(`focus-guard`))&&t.getAttribute(`data-type`)===`outside`;p.current=window.setTimeout(()=>{let e=U(l.domReference?l.domReference.ownerDocument:document);!t&&e===l.domReference||W(o.current.floatingContext?.refs.floating.current,e)||W(l.domReference,e)||i||r(!1,n,`focus`)})}}),[o,l.domReference,r,d]);return w.useMemo(()=>u?{reference:h}:{},[u,h])}function bn(e,t,n){let r=new Map,i=n===`item`,a=e;if(i&&e){let{[rt]:t,[it]:n,...r}=e;a=r}return{...n===`floating`&&{tabIndex:-1,[nt]:``},...a,...t.map(t=>{let r=t?t[n]:null;return typeof r==`function`?e?r(e):null:r}).concat(e).reduce((e,t)=>(t&&Object.entries(t).forEach(t=>{let[n,a]=t;if(!(i&&[rt,it].includes(n))){if(n.indexOf(`on`)===0){if(r.has(n)||r.set(n,[]),typeof a==`function`){var o;(o=r.get(n))==null||o.push(a),e[n]=function(){var e=[...arguments];return r.get(n)?.map(t=>t(...e)).find(e=>e!==void 0)}}}else e[n]=a}}),e),{})}}function xn(e){e===void 0&&(e=[]);let t=e.map(e=>e?.reference),n=e.map(e=>e?.floating),r=e.map(e=>e?.item),i=w.useCallback(t=>bn(t,e,`reference`),t),a=w.useCallback(t=>bn(t,e,`floating`),n),o=w.useCallback(t=>bn(t,e,`item`),r);return w.useMemo(()=>({getReferenceProps:i,getFloatingProps:a,getItemProps:o}),[i,a,o])}var Sn=`Escape`;function Cn(e,t,n){switch(e){case`vertical`:return t;case`horizontal`:return n;default:return t||n}}function wn(e,t){return Cn(t,e===st||e===ct,e===at||e===ot)}function Tn(e,t,n){return Cn(t,e===ct,n?e===at:e===ot)||e===`Enter`||e===` `||e===``}function En(e,t,n){return Cn(t,n?e===at:e===ot,e===ct)}function Dn(e,t,n,r){return t===`both`||t===`horizontal`&&r&&r>1?e===Sn:Cn(t,n?e===ot:e===at,e===st)}function On(e,t){let{open:n,onOpenChange:r,elements:i,floatingId:a}=e,{listRef:o,activeIndex:s,onNavigate:l=()=>{},enabled:u=!0,selectedIndex:d=null,allowEscape:f=!1,loop:p=!1,nested:m=!1,rtl:h=!1,virtual:g=!1,focusItemOnOpen:_=`auto`,focusItemOnHover:v=!0,openOnArrowKeyDown:y=!0,disabledIndices:b=void 0,orientation:x=`vertical`,parentOrientation:S,cols:C=1,scrollItemIntoView:T=!0,virtualItemRef:E,itemSizes:D,dense:O=!1}=t,k=Y(Oe(i.floating)),A=bt(),j=xt();J(()=>{e.dataRef.current.orientation=x},[e,x]);let M=X(()=>{l(F.current===-1?null:F.current)}),N=Ee(i.domReference),P=w.useRef(_),F=w.useRef(d??-1),I=w.useRef(null),L=w.useRef(!0),ee=w.useRef(M),R=w.useRef(!!i.floating),te=w.useRef(n),z=w.useRef(!1),B=w.useRef(!1),V=Y(b),ne=Y(n),re=Y(T),ie=Y(d),[H,ae]=w.useState(),[oe,se]=w.useState(),ce=X(()=>{function e(e){if(g){var t;(t=e.id)!=null&&t.endsWith(`-fui-option`)&&(e.id=a+`-`+Math.random().toString(16).slice(2,10)),ae(e.id),j?.events.emit(`virtualfocus`,e),E&&(E.current=e)}else jt(e,{sync:z.current,preventScroll:!0})}let t=o.current[F.current],n=B.current;t&&e(t),(z.current?e=>e():requestAnimationFrame)(()=>{let r=o.current[F.current]||t;if(!r)return;t||e(r);let i=re.current;i&&ue&&(n||!L.current)&&(r.scrollIntoView==null||r.scrollIntoView(typeof i==`boolean`?{block:`nearest`,inline:`nearest`}:i))})});J(()=>{u&&(n&&i.floating?P.current&&d!=null&&(B.current=!0,F.current=d,M()):R.current&&(F.current=-1,ee.current()))},[u,n,i.floating,d,M]),J(()=>{if(u&&n&&i.floating){if(s==null){if(z.current=!1,ie.current!=null)return;if(R.current&&(F.current=-1,ce()),(!te.current||!R.current)&&P.current&&(I.current!=null||P.current===!0&&I.current==null)){let e=0,t=()=>{o.current[0]==null?(e<2&&(e?requestAnimationFrame:queueMicrotask)(t),e++):(F.current=I.current==null||Tn(I.current,x,h)||m?Be(o,V.current):Ve(o,V.current),I.current=null,M())};t()}}else ze(o,s)||(F.current=s,ce(),B.current=!1)}},[u,n,i.floating,s,ie,m,o,x,h,M,ce,V]),J(()=>{var e;if(!u||i.floating||!j||g||!R.current)return;let t=j.nodesRef.current,n=(e=t.find(e=>e.id===A))==null||(e=e.context)==null?void 0:e.elements.floating,r=U(K(i.floating)),a=t.some(e=>e.context&&W(e.context.elements.floating,r));n&&!a&&L.current&&n.focus({preventScroll:!0})},[u,i.floating,j,A,g]),J(()=>{if(!u||!j||!g||A)return;function e(e){se(e.id),E&&(E.current=e)}return j.events.on(`virtualfocus`,e),()=>{j.events.off(`virtualfocus`,e)}},[u,j,g,A,E]),J(()=>{ee.current=M,te.current=n,R.current=!!i.floating}),J(()=>{n||(I.current=null,P.current=_)},[n,_]);let le=s!=null,ue=w.useMemo(()=>{function e(e){if(!ne.current)return;let t=o.current.indexOf(e);t!==-1&&F.current!==t&&(F.current=t,M())}return{onFocus(t){let{currentTarget:n}=t;z.current=!0,e(n)},onClick:e=>{let{currentTarget:t}=e;return t.focus({preventScroll:!0})},onMouseMove(t){let{currentTarget:n}=t;z.current=!0,B.current=!1,v&&e(n)},onPointerLeave(e){let{pointerType:t}=e;if(L.current&&t!==`touch`&&(z.current=!0,v&&(F.current=-1,M(),!g))){var n;(n=k.current)==null||n.focus({preventScroll:!0})}}}},[ne,k,v,o,M,g]),de=w.useCallback(()=>{var e;return S??(j==null||(e=j.nodesRef.current.find(e=>e.id===A))==null||(e=e.context)==null||(e=e.dataRef)==null?void 0:e.current.orientation)},[A,j,S]),fe=X(e=>{if(L.current=!1,z.current=!0,e.which===229||!ne.current&&e.currentTarget===k.current)return;if(m&&Dn(e.key,x,h,C)){wn(e.key,de())||q(e),r(!1,e.nativeEvent,`list-navigation`),c(i.domReference)&&(g?j?.events.emit(`virtualfocus`,i.domReference):i.domReference.focus());return}let t=F.current,a=Be(o,b),s=Ve(o,b);if(N||(e.key===`Home`&&(q(e),F.current=a,M()),e.key===`End`&&(q(e),F.current=s,M())),C>1){let t=D||Array.from({length:o.current.length},()=>({width:1,height:1})),n=Ue(t,C,O),r=n.findIndex(e=>e!=null&&!Ke(o,e,b)),i=n.reduce((e,t,n)=>t!=null&&!Ke(o,t,b)?n:e,-1),c=n[He({current:n.map(e=>e==null?null:o.current[e])},{event:e,orientation:x,loop:p,rtl:h,cols:C,disabledIndices:Ge([...(typeof b==`function`?null:b)||o.current.map((e,t)=>Ke(o,t,b)?t:void 0),void 0],n),minIndex:r,maxIndex:i,prevIndex:We(F.current>s?a:F.current,t,n,C,e.key===ct?`bl`:e.key===(h?at:ot)?`tr`:`tl`),stopEvent:!0})];if(c!=null&&(F.current=c,M()),x===`both`)return}if(wn(e.key,x)){if(q(e),n&&!g&&U(e.currentTarget.ownerDocument)===e.currentTarget){F.current=Tn(e.key,x,h)?a:s,M();return}Tn(e.key,x,h)?p?F.current=t>=s?f&&t!==o.current.length?-1:a:Z(o,{startingIndex:t,disabledIndices:b}):F.current=Math.min(s,Z(o,{startingIndex:t,disabledIndices:b})):p?F.current=t<=a?f&&t!==-1?o.current.length:s:Z(o,{startingIndex:t,decrement:!0,disabledIndices:b}):F.current=Math.max(a,Z(o,{startingIndex:t,decrement:!0,disabledIndices:b})),ze(o,F.current)&&(F.current=-1),M()}}),pe=w.useMemo(()=>g&&n&&le&&{"aria-activedescendant":oe||H},[g,n,le,oe,H]),me=w.useMemo(()=>({"aria-orientation":x===`both`?void 0:x,...N?{}:pe,onKeyDown:fe,onPointerMove(){L.current=!0}}),[pe,fe,x,N]),he=w.useMemo(()=>{function e(e){_===`auto`&&Ne(e.nativeEvent)&&(P.current=!0)}function t(e){P.current=_,_===`auto`&&Pe(e.nativeEvent)&&(P.current=!0)}return{...pe,onKeyDown(e){L.current=!1;let t=e.key.startsWith(`Arrow`),i=[`Home`,`End`].includes(e.key),a=t||i,s=En(e.key,x,h),c=Dn(e.key,x,h,C),l=En(e.key,de(),h),u=wn(e.key,x),f=(m?l:u)||e.key===`Enter`||e.key.trim()===``;if(g&&n){let t=j?.nodesRef.current.find(e=>e.parentId==null),n=j&&t?Ae(j.nodesRef.current,t.id):null;if(a&&n&&E){let t=new KeyboardEvent(`keydown`,{key:e.key,bubbles:!0});if(s||c){let r=n.context?.elements.domReference===e.currentTarget,i=c&&!r?n.context?.elements.domReference:s?o.current.find(e=>e?.id===H):null;i&&(q(e),i.dispatchEvent(t),se(void 0))}if((u||i)&&n.context&&n.context.open&&n.parentId&&e.currentTarget!==n.context.elements.domReference){var p;q(e),(p=n.context.elements.domReference)==null||p.dispatchEvent(t);return}}return fe(e)}if(n||y||!t){if(f){let t=wn(e.key,de());I.current=m&&t?null:e.key}m?l&&(q(e),n?(F.current=Be(o,V.current),M()):r(!0,e.nativeEvent,`list-navigation`)):u&&(d!=null&&(F.current=d),q(e),!n&&y?r(!0,e.nativeEvent,`list-navigation`):fe(e),n&&M())}},onFocus(){n&&!g&&(F.current=-1,M())},onPointerDown:t,onPointerEnter:t,onMouseDown:e,onClick:e}},[H,pe,C,fe,V,_,o,m,M,r,n,y,x,de,h,d,j,g,E]);return w.useMemo(()=>u?{reference:he,floating:me,item:ue}:{},[u,he,me,ue])}var kn=new Map([[`select`,`listbox`],[`combobox`,`listbox`],[`label`,!1]]);function An(e,t){t===void 0&&(t={});let{open:n,elements:r,floatingId:i}=e,{enabled:a=!0,role:o=`dialog`}=t,s=gt(),c=r.domReference?.id||s,l=w.useMemo(()=>Oe(r.floating)?.id||i,[r.floating,i]),u=kn.get(o)??o,d=bt()!=null,f=w.useMemo(()=>u===`tooltip`||o===`label`?{[`aria-`+(o===`label`?`labelledby`:`describedby`)]:n?l:void 0}:{"aria-expanded":n?`true`:`false`,"aria-haspopup":u===`alertdialog`?`dialog`:u,"aria-controls":n?l:void 0,...u===`listbox`&&{role:`combobox`},...u===`menu`&&{id:c},...u===`menu`&&d&&{role:`menuitem`},...o===`select`&&{"aria-autocomplete":`none`},...o===`combobox`&&{"aria-autocomplete":`list`}},[u,l,d,n,c,o]),p=w.useMemo(()=>{let e={id:l,...u&&{role:u}};return u===`tooltip`||o===`label`?e:{...e,...u===`menu`&&{"aria-labelledby":c}}},[u,l,c,o]),m=w.useCallback(e=>{let{active:t,selected:n}=e,r={role:`option`,...t&&{id:l+`-fui-option`}};switch(o){case`select`:case`combobox`:return{...r,"aria-selected":n}}return{}},[l,o]);return w.useMemo(()=>a?{reference:f,floating:p,item:m}:{},[a,f,p,m])}function jn(e,t){let[n,r]=w.useState(e);return e&&!n&&r(!0),w.useEffect(()=>{if(!e&&n){let e=setTimeout(()=>r(!1),t);return()=>clearTimeout(e)}},[e,n,t]),n}function Mn(e,t){t===void 0&&(t={});let{open:n,elements:{floating:r}}=e,{duration:i=250}=t,a=(typeof i==`number`?i:i.close)||0,[o,s]=w.useState(`unmounted`),c=jn(n,a);return!c&&o===`close`&&s(`unmounted`),J(()=>{if(r){if(n){s(`initial`);let e=requestAnimationFrame(()=>{et.flushSync(()=>{s(`open`)})});return()=>{cancelAnimationFrame(e)}}s(`close`)}},[n,r]),{isMounted:c,status:o}}function Nn(e,t){let{open:n,dataRef:r}=e,{listRef:i,activeIndex:a,onMatch:o,onTypingChange:s,enabled:c=!0,findMatch:l=null,resetMs:u=750,ignoreKeys:d=[],selectedIndex:f=null}=t,p=w.useRef(-1),m=w.useRef(``),h=w.useRef(f??a??-1),g=w.useRef(null),_=X(o),v=X(s),y=Y(l),b=Y(d);J(()=>{n&&($(p),g.current=null,m.current=``)},[n]),J(()=>{n&&m.current===``&&(h.current=f??a??-1)},[n,f,a]);let x=X(e=>{e?r.current.typing||(r.current.typing=e,v(e)):r.current.typing&&(r.current.typing=e,v(e))}),S=X(e=>{function t(e,t,n){let r=y.current?y.current(t,n):t.find(e=>e?.toLocaleLowerCase().indexOf(n.toLocaleLowerCase())===0);return r?e.indexOf(r):-1}let r=i.current;if(m.current.length>0&&m.current[0]!==` `&&(t(r,r,m.current)===-1?x(!1):e.key===` `&&q(e)),r==null||b.current.includes(e.key)||e.key.length!==1||e.ctrlKey||e.metaKey||e.altKey)return;n&&e.key!==` `&&(q(e),x(!0)),r.every(e=>!e||e[0]?.toLocaleLowerCase()!==e[1]?.toLocaleLowerCase())&&m.current===e.key&&(m.current=``,h.current=g.current),m.current+=e.key,$(p),p.current=window.setTimeout(()=>{m.current=``,h.current=g.current,x(!1)},u);let a=h.current,o=t(r,[...r.slice((a||0)+1),...r.slice(0,(a||0)+1)],m.current);o===-1?e.key!==` `&&(m.current=``,x(!1)):(_(o),g.current=o)}),C=w.useMemo(()=>({onKeyDown:S}),[S]),T=w.useMemo(()=>({onKeyDown:S,onKeyUp(e){e.key===` `&&x(!1)}}),[S,x]);return w.useMemo(()=>c?{reference:C,floating:T}:{},[c,C,T])}var Pn={line:`color-mix(in oklab, currentColor 55%, transparent)`,wash:`color-mix(in oklab, currentColor 8%, transparent)`,activeWash:`color-mix(in oklab, currentColor 15%, transparent)`,radius:`2px`},Fn=`data-emdash-bubble-popup`,In=w.createContext(null),Ln=w.createContext(!0);function Rn(){let[e]=w.useState(()=>{if(typeof document>`u`)return null;let e=document.createElement(`div`);return e.className=`emdash-inline-ui`,e});return w.useLayoutEffect(()=>{if(e)return document.body.append(e),()=>e.remove()},[e]),e}function zn(e,t){e.isConnected||(t.append(e),queueMicrotask(()=>{e.style.visibility===`hidden`&&e.remove()}))}function Bn(e){return{name:`transformOrigin`,fn:({x:t,y:n,placement:r,rects:i,elements:a})=>{let o=a.reference.getBoundingClientRect(),s=e?.()??o,c=r.startsWith(`top`)?s.top:s.bottom;return{data:{x:i.reference.x+s.left+s.width/2-o.left-t,y:i.reference.y+c-o.top-n}}}}}function Vn(e){return e?{transformOrigin:`${e.x}px ${e.y}px`}:{}}function Hn(e,t){w.useLayoutEffect(()=>{e&&t()},[e,t])}var Un={open:400,close:0};function Wn({children:e}){return(0,Q.jsx)(Ot,{delay:Un,timeoutMs:400,children:e})}function Gn(e){let t=w.useContext(In),n=w.useContext(Ln),[r,i]=w.useState(!1),a=r&&n;w.useEffect(()=>{n||i(!1)},[n]);let o=w.useRef(null),{refs:s,floatingStyles:c,context:l,placement:u,middlewareData:d,isPositioned:f,update:m}=_n({open:a,onOpenChange:i,placement:`top`,strategy:`fixed`,transform:!1,middleware:[_(10),y({padding:8}),h({padding:8}),b({element:o}),Bn()],whileElementsMounted:p});Hn(a,m);let{delayRef:g,isInstantPhase:v,hasProvider:x}=kt(l),{getReferenceProps:S,getFloatingProps:C}=xn([Et(l,{delay:()=>x?g.current:Un,mouseOnly:!0}),yn(l,{visibleOnly:!0}),hn(l,{referencePress:!0})]),{isMounted:T,status:E}=Mn(l,{duration:v||!n?0:150}),D=T?(0,Q.jsx)(Yt,{root:t,children:(0,Q.jsxs)(`div`,{ref:s.setFloating,style:{...c,...Vn(d.transformOrigin),visibility:f||E===`close`?void 0:`hidden`},className:`emdash-inline-ui-tooltip`,"data-status":E,"data-instant":v?``:void 0,dir:`auto`,"aria-hidden":`true`,...C(),children:[e,(0,Q.jsxs)(`svg`,{ref:o,width:`20`,height:`10`,viewBox:`0 0 20 10`,className:`emdash-inline-ui-tooltip-arrow`,"data-side":u.startsWith(`bottom`)?`bottom`:`top`,style:{left:d.arrow?.x},children:[(0,Q.jsx)(`path`,{className:`emdash-inline-ui-tooltip-arrow-fill`,d:`M9.66437 2.60207L4.80758 6.97318C4.07308 7.63423 3.11989 8 2.13172 8H0V10H20V8H18.5349C17.5468 8 16.5936 7.63423 15.8591 6.97318L11.0023 2.60207C10.622 2.2598 10.0447 2.25979 9.66437 2.60207Z`}),(0,Q.jsx)(`path`,{className:`emdash-inline-ui-tooltip-arrow-shadow`,d:`M8.99542 1.85876C9.75604 1.17425 10.9106 1.17422 11.6713 1.85878L16.5281 6.22989C17.0789 6.72568 17.7938 7.00001 18.5349 7.00001L15.89 7L11.0023 2.60207C10.622 2.2598 10.0447 2.2598 9.66436 2.60207L4.77734 7L2.13171 7.00001C2.87284 7.00001 3.58774 6.72568 4.13861 6.22989L8.99542 1.85876Z`}),(0,Q.jsx)(`path`,{className:`emdash-inline-ui-tooltip-arrow-stroke`,d:`M10.3333 3.34539L5.47654 7.71648C4.55842 8.54279 3.36693 9 2.13172 9H0V8H2.13172C3.11989 8 4.07308 7.63423 4.80758 6.97318L9.66437 2.60207C10.0447 2.25979 10.622 2.2598 11.0023 2.60207L15.8591 6.97318C16.5936 7.63423 17.5468 8 18.5349 8H20V9H18.5349C17.2998 9 16.1083 8.54278 15.1901 7.71648L10.3333 3.34539Z`})]})]})}):null;return{setReference:s.setReference,getReferenceProps:S,tooltip:D}}function Kn({label:e,active:t,onClick:n,children:r}){let{setReference:i,getReferenceProps:a,tooltip:o}=Gn(e);return(0,Q.jsxs)(Q.Fragment,{children:[(0,Q.jsx)(`button`,{ref:i,type:`button`,className:`emdash-inline-ui-button`,"aria-label":e,"aria-pressed":t,...a({onMouseDown:e=>e.preventDefault(),onClick:n}),children:r}),o]})}function qn({label:e,icon:t,tooltip:n,pressed:r,expanded:i,buttonRef:a,onClick:o}){let{setReference:s,getReferenceProps:c,tooltip:l}=Gn(n??e),u=tt([s,a]),d=w.useId();return(0,Q.jsxs)(Q.Fragment,{children:[(0,Q.jsxs)(`button`,{ref:u,type:`button`,className:`emdash-inline-ui-trigger emdash-inline-ui-text-button`,"aria-pressed":r,"aria-haspopup":i===void 0?void 0:`dialog`,"aria-expanded":i,"aria-describedby":n===void 0?void 0:d,"data-open":i?``:void 0,...c({onMouseDown:e=>e.preventDefault(),onClick:o}),children:[t,(0,Q.jsx)(`span`,{className:`emdash-inline-ui-text-button-label`,children:e}),n!==void 0&&(0,Q.jsx)(`span`,{id:d,"aria-hidden":`true`,className:`emdash-inline-ui-sr-only`,children:n})]}),n===void 0?null:l]})}function Jn(){return(0,Q.jsx)(`div`,{"aria-hidden":`true`,className:`emdash-inline-ui-separator`})}function Yn({editor:e,label:t,open:n,onOpenChange:r,placement:i,iconOnly:a,trigger:o,groups:s}){let c=w.useContext(In),l=w.useRef([]),u=w.useRef([]),[d,f]=w.useState(null),m=w.useRef(null),v=()=>{e.isDestroyed||e.view.focus()},{refs:b,floatingStyles:S,context:C,middlewareData:T,isPositioned:E,update:D}=_n({open:n,onOpenChange:(e,t,n)=>{r(e),!e&&n===`escape-key`&&v()},placement:i,strategy:`fixed`,transform:!1,middleware:[_(4),y({padding:8}),h({padding:8}),x({padding:8,apply:({availableHeight:e,elements:t})=>{t.floating.style.maxHeight=`${Math.min(416,Math.max(0,e))}px`}}),Bn(()=>m.current?.getBoundingClientRect()??new DOMRect)],whileElementsMounted:p});w.useLayoutEffect(()=>{let e=m.current?.closest(`[role="toolbar"]`)?.parentElement;if(!e)return;let t=new DOMRect;b.setPositionReference({contextElement:e,getBoundingClientRect:()=>(e.isConnected&&(t=e.getBoundingClientRect()),t)})},[b]),Hn(n,D);let O=tt([b.setReference,m]),{isMounted:k,status:A}=Mn(C,{duration:{open:100,close:75}}),{getReferenceProps:j,getFloatingProps:M,getItemProps:N}=xn([dn(C),hn(C),An(C,{role:`menu`}),On(C,{listRef:l,activeIndex:d,onNavigate:f,loop:!0}),Nn(C,{listRef:u,activeIndex:d,onMatch:n?f:void 0})]),P=0;return(0,Q.jsxs)(Q.Fragment,{children:[(0,Q.jsx)(`button`,{ref:O,type:`button`,className:`emdash-inline-ui-trigger`,"aria-label":t,"data-icon-only":a?``:void 0,"data-open":n?``:void 0,...j({onMouseDown:e=>e.preventDefault()}),children:o}),k&&(0,Q.jsx)(Yt,{root:c,children:(0,Q.jsx)(sn,{context:C,modal:!1,returnFocus:!1,disabled:A===`close`,children:(0,Q.jsx)(`div`,{ref:b.setFloating,style:{...S,...Vn(T.transformOrigin),visibility:E||A===`close`?void 0:`hidden`},className:`emdash-inline-ui-menu`,"data-status":A,"data-emdash-bubble-popup":``,...M({onKeyDown:e=>{e.key===`Tab`&&(e.preventDefault(),r(!1),v())}}),children:s.map((e,t)=>(0,Q.jsxs)(w.Fragment,{children:[t>0&&(0,Q.jsx)(`div`,{role:`separator`,className:`emdash-inline-ui-menu-separator`}),(0,Q.jsxs)(`div`,{role:`group`,"aria-label":e.label,children:[e.label&&(0,Q.jsx)(`div`,{"aria-hidden":`true`,className:`emdash-inline-ui-menu-label`,children:e.label}),e.items.map(e=>{let t=P++;return(0,Q.jsxs)(`button`,{ref:n=>{l.current[t]=n,u.current[t]=e.label},type:`button`,role:e.role??`menuitem`,"aria-checked":e.role?e.checked===!0:void 0,disabled:e.disabled,tabIndex:d===t?0:-1,className:`emdash-inline-ui-menu-item`,"data-highlighted":d===t?``:void 0,...N({onClick:()=>{r(!1),e.onSelect()}}),children:[(0,Q.jsx)(e.icon,{className:`emdash-inline-ui-menu-icon`,"aria-hidden":`true`}),(0,Q.jsx)(`span`,{className:`emdash-inline-ui-menu-text`,children:e.label}),e.checked&&(0,Q.jsx)(g,{className:`emdash-inline-ui-menu-check`,"aria-hidden":`true`})]},e.label)})]})]},e.label??t))})})})]})}var Xn=`button:not([disabled]), a[href], input`;function Zn(e,t){w.useEffect(()=>{let n=e.view.dom,r=e=>{if(e.key!==`Tab`||e.shiftKey||e.altKey||e.ctrlKey||e.metaKey||e.defaultPrevented||e.isComposing)return;let n=t.querySelector(`[role="toolbar"]`)?.querySelector(Xn);n&&(e.preventDefault(),n.focus())};return n.addEventListener(`keydown`,r),()=>n.removeEventListener(`keydown`,r)},[e,t])}var Qn=`a[href], button, input, select, textarea, [tabindex], [contenteditable="true"]`;function $n(e){let t=e.view.dom;for(let e of document.querySelectorAll(Qn))if(!(e.tabIndex<0||t.contains(e)||e.closest(`.emdash-inline-ui`))&&t.compareDocumentPosition(e)&Node.DOCUMENT_POSITION_FOLLOWING&&(e.focus(),document.activeElement===e))return!0;return!1}function er(e,t){if(e.nativeEvent.isComposing||e.defaultPrevented)return;let n=e.currentTarget,r=[...n.querySelectorAll(Xn)];if(e.key===`Escape`||e.key===`Tab`&&e.shiftKey&&document.activeElement===r[0]){e.preventDefault(),t.isDestroyed||t.view.focus();return}if(e.key===`Tab`&&!e.shiftKey&&document.activeElement===r.at(-1)&&$n(t)){e.preventDefault();return}let i=[...n.querySelectorAll(`button:not([disabled]), a[href]`)].filter(e=>e.getClientRects().length>0),a=i.findIndex(e=>e===document.activeElement);if(a===-1)return;let o=getComputedStyle(n).direction===`rtl`?-1:1,s;switch(e.key){case`ArrowRight`:s=a+o;break;case`ArrowLeft`:s=a-o;break;case`Home`:s=0;break;case`End`:s=i.length-1;break;default:return}e.preventDefault(),i[(s+i.length)%i.length]?.focus()}function tr(e){if(!(e instanceof HTMLElement)||typeof e.animate!=`function`)return;let t=window.matchMedia(`(prefers-reduced-motion: reduce)`).matches;e.animate(t?[{opacity:0},{opacity:1}]:[{opacity:0,transform:`translateY(2px) scale(0.98)`},{opacity:1,transform:`none`}],{duration:120,easing:`cubic-bezier(0.23, 1, 0.32, 1)`})}var nr=`
	@property --emdash-inline-ui-fade-start {
		syntax: "<length>";
		inherits: false;
		initial-value: 0px;
	}
	@property --emdash-inline-ui-fade-end {
		syntax: "<length>";
		inherits: false;
		initial-value: 0px;
	}
	@keyframes emdash-inline-ui-scroll-fade {
		0% { --emdash-inline-ui-fade-start: 0px; }
		10%, 100% { --emdash-inline-ui-fade-start: 24px; }
		0%, 90% { --emdash-inline-ui-fade-end: 24px; }
		100% { --emdash-inline-ui-fade-end: 0px; }
	}
	@keyframes emdash-inline-ui-menu-in {
		from { opacity: 0; scale: 0.97; }
	}
	@keyframes emdash-inline-ui-tooltip-in {
		from { opacity: 0; scale: 0.9; }
	}
	.emdash-inline-ui {
		position: absolute;
		inset-block-start: 0;
		inset-inline-start: 0;
		z-index: 1000000;
		color-scheme: light dark;
		--emdash-ui-surface: light-dark(#fff, oklch(20.5% 0 0));
		--emdash-ui-raised: light-dark(#fff, oklch(17% 0 0));
		--emdash-ui-text: light-dark(#1d2327, oklch(97% 0 0));
		--emdash-ui-subtle: light-dark(#646970, oklch(70.8% 0 0));
		--emdash-ui-placeholder: light-dark(oklch(70.8% 0 0), oklch(55.6% 0 0));
		--emdash-ui-tint: light-dark(#f0f0f1, oklch(26.9% 0 0));
		--emdash-ui-line: light-dark(oklch(14.5% 0 0 / 0.1), oklch(32% 0 0));
		--emdash-ui-hairline: light-dark(oklch(93.5% 0 0), oklch(26.9% 0 0));
		--emdash-ui-fill: light-dark(#dcdcde, oklch(26.9% 0 0));
		--emdash-ui-link: light-dark(oklch(42.4% 0.199 265.638), oklch(70.7% 0.165 254.624));
		--emdash-ui-danger: light-dark(oklch(50.5% 0.213 27.518), oklch(70.4% 0.191 22.216));
		--emdash-ui-danger-ring: light-dark(oklch(63.7% 0.237 25.331), oklch(57.7% 0.245 27.325));
		--emdash-ui-focus: light-dark(oklch(15% 0 0), oklch(93.5% 0 0));
		--emdash-ui-brand: light-dark(oklch(57.72% 0.2324 260), oklch(51.948% 0.2324 260));
		--emdash-ui-tip-shadow: light-dark(oklch(92.8% 0.006 264.531), transparent);
		--emdash-ui-tip-stroke: light-dark(transparent, oklch(26.9% 0 0));
		--emdash-ui-shadow: 0 10px 15px -3px rgb(0 0 0 / 0.1), 0 4px 6px -4px rgb(0 0 0 / 0.1);
		color: var(--emdash-ui-text);
		font-family: ui-sans-serif, system-ui, sans-serif, "Apple Color Emoji", "Segoe UI Emoji",
			"Segoe UI Symbol", "Noto Color Emoji";
		font-size: 14px;
		font-style: normal;
		font-weight: 400;
		line-height: 20px;
		letter-spacing: normal;
		text-align: start;
		text-transform: none;
		-webkit-font-smoothing: antialiased;
		-moz-osx-font-smoothing: grayscale;
	}
	.emdash-inline-ui :where(*, *::before, *::after) {
		box-sizing: border-box;
	}
	.emdash-inline-ui :where(button, input, a) {
		min-width: 0;
		min-height: 0;
		margin: 0;
		font: inherit;
		color: inherit;
		letter-spacing: inherit;
		text-decoration: none;
		text-shadow: none;
		text-transform: none;
	}
	.emdash-inline-ui :where(svg) {
		display: block;
		flex: none;
	}
	.emdash-inline-ui-bar,
	.emdash-inline-ui-menu,
	.emdash-inline-ui .emdash-slash-menu {
		border-radius: 10px;
		background: var(--emdash-ui-surface);
		box-shadow: 0 0 0 1px var(--emdash-ui-line), var(--emdash-ui-shadow);
	}
	.emdash-inline-ui-bar {
		display: flex;
		max-width: 100%;
		align-items: center;
		gap: 2px;
		padding: 4px;
	}
	.emdash-inline-ui-toolbar {
		display: flex;
		min-width: 0;
		align-items: center;
		gap: 2px;
		margin: -4px;
		padding: 4px;
		overflow-x: auto;
		scroll-padding-inline: 4px;
		border-radius: inherit;
		scrollbar-width: none;
		animation: emdash-inline-ui-scroll-fade linear;
		animation-timeline: scroll(self inline);
		mask-image: linear-gradient(
			to var(--emdash-inline-ui-fade-direction, right),
			transparent,
			black var(--emdash-inline-ui-fade-start),
			black calc(100% - var(--emdash-inline-ui-fade-end)),
			transparent
		);
	}
	.emdash-inline-ui-toolbar:dir(rtl) {
		--emdash-inline-ui-fade-direction: left;
	}
	.emdash-inline-ui-toolbar::-webkit-scrollbar {
		display: none;
	}
	.emdash-inline-ui-button,
	.emdash-inline-ui-trigger {
		display: inline-flex;
		flex: none;
		height: 32px;
		align-items: center;
		justify-content: center;
		gap: 4px;
		padding: 0;
		border: 0;
		border-radius: 6px;
		background: transparent;
		color: var(--emdash-ui-text);
		cursor: pointer;
		outline: none;
		box-shadow: none;
		font-size: 14px;
		line-height: 20px;
		-webkit-tap-highlight-color: transparent;
	}
	.emdash-inline-ui-button {
		width: 32px;
	}
	.emdash-inline-ui-trigger {
		padding-inline: 8px;
		cursor: default;
	}
	.emdash-inline-ui-trigger[data-icon-only] {
		width: 32px;
		padding-inline: 0;
	}
	.emdash-inline-ui-button:hover,
	.emdash-inline-ui-trigger:hover,
	.emdash-inline-ui-trigger[data-open] {
		background: var(--emdash-ui-tint);
	}
	.emdash-inline-ui-button[aria-pressed="true"],
	.emdash-inline-ui-trigger[aria-pressed="true"] {
		background: var(--emdash-ui-tint);
		color: var(--emdash-ui-link);
	}
	.emdash-inline-ui-text-button {
		gap: 6px;
		cursor: pointer;
	}
	.emdash-inline-ui-text-button > svg {
		width: 16px;
		height: 16px;
	}
	.emdash-inline-ui-button:focus-visible {
		box-shadow: 0 0 0 2px var(--emdash-ui-brand);
	}
	.emdash-inline-ui-trigger:focus-visible,
	.emdash-inline-ui-link-url:focus-visible {
		box-shadow: 0 0 0 2px color-mix(in oklch, var(--emdash-ui-focus) 50%, transparent);
	}
	.emdash-inline-ui-button svg,
	.emdash-inline-ui-trigger > svg:only-child {
		width: 16px;
		height: 16px;
	}
	.emdash-inline-ui-trigger-label {
		max-width: 128px;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.emdash-inline-ui-caret {
		width: 12px;
		height: 12px;
		color: var(--emdash-ui-subtle);
	}
	.emdash-inline-ui-separator {
		flex: none;
		width: 1px;
		height: 20px;
		margin-inline: 2px;
		background: var(--emdash-ui-hairline);
	}
	.emdash-inline-ui-link-edit {
		display: flex;
		min-width: 0;
		align-items: flex-start;
		gap: 4px;
	}
	.emdash-inline-ui-field {
		display: flex;
		min-width: 0;
		flex-direction: column;
		gap: 4px;
	}
	.emdash-inline-ui-field-row {
		display: flex;
		min-width: 0;
		align-items: center;
		gap: 4px;
	}
	.emdash-inline-ui-input {
		width: 288px;
		min-width: 0;
		max-width: 100%;
		height: 32px;
		padding: 0 12px;
		border: 0;
		border-radius: 8px;
		background: var(--emdash-ui-surface);
		box-shadow: 0 0 0 1px var(--emdash-ui-line);
		color: var(--emdash-ui-text);
		font-size: 14px;
		line-height: 20px;
		outline: none;
	}
	.emdash-inline-ui-input::placeholder {
		color: var(--emdash-ui-placeholder);
		opacity: 1;
	}
	.emdash-inline-ui-input:focus {
		box-shadow: 0 0 0 1.5px color-mix(in oklch, var(--emdash-ui-focus) 50%, transparent);
	}
	.emdash-inline-ui-input[aria-invalid="true"] {
		box-shadow: 0 0 0 1px var(--emdash-ui-danger-ring);
	}
	.emdash-inline-ui-input[aria-invalid="true"]:focus {
		box-shadow: 0 0 0 1.5px color-mix(in oklch, var(--emdash-ui-danger-ring) 50%, transparent);
	}
	.emdash-inline-ui-field-error {
		max-width: 288px;
		margin: 0;
		padding: 4px 8px;
		color: var(--emdash-ui-danger);
		font-size: 12px;
		line-height: 16px;
	}
	.emdash-inline-ui-link-preview {
		max-width: min(448px, calc(100vw - 16px));
	}
	.emdash-inline-ui-link-globe {
		width: 16px;
		height: 16px;
		margin-inline-start: 6px;
		color: var(--emdash-ui-subtle);
	}
	.emdash-inline-ui-link-url {
		min-width: 0;
		overflow: hidden;
		padding-inline: 6px;
		border-radius: 4px;
		color: var(--emdash-ui-link);
		font-size: 14px;
		outline: none;
		text-decoration: none;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.emdash-inline-ui-link-url:hover {
		text-decoration: underline;
	}
	span.emdash-inline-ui-link-url {
		color: var(--emdash-ui-subtle);
	}
	.emdash-inline-ui-menu {
		min-width: 224px;
		overflow-y: auto;
		overscroll-behavior: contain;
		padding: 4px;
		outline: none;
	}
	/*
	 * Entrances are animations: floating-ui leaves its opening status before
	 * the first paint, so a transition from it would never run. Exits are
	 * transitions, as the closing status keeps the element on the page.
	 */
	.emdash-inline-ui-menu,
	.emdash-inline-ui .emdash-slash-menu {
		animation: emdash-inline-ui-menu-in 100ms cubic-bezier(0, 0, 0.2, 1);
		transition: opacity 75ms cubic-bezier(0, 0, 0.2, 1);
	}
	.emdash-inline-ui-menu[data-status="close"],
	.emdash-inline-ui .emdash-slash-menu[data-status="close"] {
		opacity: 0;
		pointer-events: none;
	}
	.emdash-inline-ui-menu-label {
		padding: 6px 8px 2px;
		color: var(--emdash-ui-subtle);
		font-size: 12px;
		font-weight: 500;
		line-height: 16px;
		user-select: none;
	}
	.emdash-inline-ui-menu-separator {
		height: 1px;
		margin: 4px -4px;
		background: var(--emdash-ui-hairline);
	}
	.emdash-inline-ui-menu-item {
		display: flex;
		width: 100%;
		height: 32px;
		align-items: center;
		gap: 8px;
		padding: 0 8px;
		border: 0;
		border-radius: 6px;
		background: transparent;
		color: var(--emdash-ui-text);
		cursor: default;
		outline: none;
		text-align: start;
		user-select: none;
	}
	.emdash-inline-ui-menu-item[data-highlighted] {
		background: var(--emdash-ui-tint);
	}
	.emdash-inline-ui-menu-item:disabled {
		opacity: 0.5;
		pointer-events: none;
	}
	.emdash-inline-ui-menu-icon {
		width: 16px;
		height: 16px;
		color: var(--emdash-ui-subtle);
	}
	.emdash-inline-ui-menu-check {
		width: 16px;
		height: 16px;
	}
	.emdash-inline-ui-menu-text {
		min-width: 0;
		flex: 1;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.emdash-inline-ui-tooltip {
		padding: 6px 10px;
		border-radius: 6px;
		background: var(--emdash-ui-raised);
		box-shadow: 0 10px 15px -3px var(--emdash-ui-tip-shadow), 0 4px 6px -4px var(--emdash-ui-tip-shadow);
		color: var(--emdash-ui-text);
		font-size: 13px;
		line-height: calc(1 / 0.85);
		outline: 1px solid var(--emdash-ui-fill);
		pointer-events: none;
		width: max-content;
		max-width: min(288px, calc(100vw - 16px));
		overflow-wrap: break-word;
		animation: emdash-inline-ui-tooltip-in 150ms cubic-bezier(0.4, 0, 0.2, 1);
		transition-property: scale, opacity;
		transition-duration: 150ms;
		transition-timing-function: cubic-bezier(0.4, 0, 0.2, 1);
	}
	.emdash-inline-ui-tooltip[data-status="close"] {
		scale: 0.9;
		opacity: 0;
	}
	.emdash-inline-ui-tooltip[data-instant] {
		animation: none;
		transition-duration: 0ms;
	}
	.emdash-inline-ui-tooltip-arrow {
		position: absolute;
		display: block;
	}
	.emdash-inline-ui-tooltip-arrow[data-side="top"] {
		bottom: -8px;
		rotate: 180deg;
	}
	.emdash-inline-ui-tooltip-arrow[data-side="bottom"] {
		top: -8px;
	}
	.emdash-inline-ui-tooltip-arrow-fill {
		fill: var(--emdash-ui-raised);
	}
	.emdash-inline-ui-tooltip-arrow-shadow {
		fill: var(--emdash-ui-tip-shadow);
	}
	.emdash-inline-ui-tooltip-arrow-stroke {
		fill: var(--emdash-ui-tip-stroke);
	}
	.emdash-inline-ui .emdash-slash-menu {
		display: flex;
		width: 320px;
		max-width: calc(100vw - 16px);
		flex-direction: column;
		overflow: hidden;
	}
	.emdash-slash-menu-viewport {
		min-height: 0;
		flex: 1;
		overflow-y: auto;
		overscroll-behavior: contain;
		padding: 4px;
		scroll-padding-block: 4px;
	}
	.emdash-slash-menu-group-label {
		padding: 6px 8px 2px;
		color: var(--emdash-ui-subtle);
		font-size: 12px;
		font-weight: 500;
		line-height: 16px;
		user-select: none;
	}
	[role="group"] + [role="group"] > .emdash-slash-menu-group-label {
		padding-block-start: 12px;
	}
	.emdash-slash-menu-item {
		display: flex;
		width: 100%;
		height: 32px;
		align-items: center;
		gap: 10px;
		padding: 0 8px;
		border: 0;
		border-radius: 6px;
		background: transparent;
		color: var(--emdash-ui-text);
		cursor: default;
		outline: none;
		text-align: start;
	}
	.emdash-slash-menu-item[aria-current="true"] {
		background: var(--emdash-ui-tint);
	}
	.emdash-slash-menu-icon {
		width: 18px;
		height: 18px;
		color: var(--emdash-ui-subtle);
	}
	.emdash-slash-menu-title {
		min-width: 0;
		flex: 1;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.emdash-slash-menu-markdown {
		flex: none;
		padding-inline-start: 12px;
		color: var(--emdash-ui-subtle);
		font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
		font-size: 12px;
		line-height: 16px;
	}
	.emdash-slash-menu-empty {
		margin: 0;
		padding: 6px 8px;
		color: var(--emdash-ui-subtle);
	}
	.emdash-slash-menu-footer {
		display: flex;
		flex: none;
		align-items: center;
		gap: 12px;
		padding: 8px 12px;
		border-block-start: 1px solid var(--emdash-ui-hairline);
		color: var(--emdash-ui-subtle);
		font-size: 12px;
		line-height: 16px;
	}
	.emdash-slash-menu-footer-text {
		min-width: 0;
		flex: 1;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.emdash-inline-ui-sr-only {
		position: absolute;
		width: 1px;
		height: 1px;
		overflow: hidden;
		clip-path: inset(50%);
		white-space: nowrap;
	}
	@media (max-width: 639px) {
		.emdash-inline-ui-text-button {
			width: 32px;
			padding-inline: 0;
		}
		.emdash-inline-ui-text-button-label {
			position: absolute;
			width: 1px;
			height: 1px;
			overflow: hidden;
			clip-path: inset(50%);
			white-space: nowrap;
		}
	}
	@media (pointer: coarse) {
		.emdash-inline-ui-button,
		.emdash-inline-ui-trigger,
		.emdash-inline-ui-input {
			height: 44px;
		}
		/* iOS zooms the page into a field with smaller text. */
		.emdash-inline-ui-input {
			font-size: 16px;
		}
		.emdash-inline-ui-button,
		.emdash-inline-ui-trigger[data-icon-only] {
			width: 44px;
		}
		.emdash-inline-ui-menu-item,
		.emdash-slash-menu-item {
			height: 44px;
		}
		.emdash-slash-menu-esc {
			display: none;
		}
	}
	@media (max-width: 639px) and (pointer: coarse) {
		.emdash-inline-ui-text-button {
			width: 44px;
		}
	}
	@media (prefers-reduced-motion: reduce) {
		.emdash-inline-ui-menu,
		.emdash-inline-ui-tooltip,
		.emdash-inline-ui .emdash-slash-menu {
			animation: none;
			transition: none;
		}
	}
`;export{tt as C,xn as S,Mn as T,Pn as _,Yn as a,hn as b,qn as c,er as d,Vn as f,Zn as g,Rn as h,Kn as i,Wn as l,Bn as m,In as n,Jn as o,tr as p,Fn as r,Ln as s,nr as t,zn as u,sn as v,An as w,_n as x,Yt as y};