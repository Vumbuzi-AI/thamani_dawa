import{t as e}from"./UserAvatar-BNJIa48D.BXUB1zdt.js";import{C as t,S as n,_ as r,b as i,f as a,h as o,m as s,t as c,v as l,w as u,x as d,y as f}from"./inline-editor-ui.BeMQv_yy.js";import{Hi as p,Jr as m,Si as h,Zr as g,_i as _,a as v,gi as y,sr as b}from"./index.es.vhTp0__r.js";import{a as x,n as S}from"./react-dom.BH9qtNIU.js";import{t as C}from"./client.Bfi7vjIe.js";var w=x(S(),1),T=C(),E=p(),D=/<@([^<>\s]{1,64})>/g,O=/<@/g,k=/\{(\w+)\}/g,A=4,j=2,M=6,N=8,P=480,F=240;function I(e,t,n,r){let i={above:e.top-M-N,below:t-e.bottom-M-N},a=Math.min(n,P),o=i.below>=i.above?`below`:`above`,s;s=r&&r!==`cover`&&i[r]>=Math.min(a,F)?r:r===`cover`&&i[o]<F?`cover`:a<=i.below?`below`:a<=i.above?`above`:i[o]>=F?o:`cover`;let c=s===`cover`?t-16:i[s];return{side:s,maxHeight:Math.min(P,c)}}function L(e){let t=e.querySelector(`.emdash-comments-body`);return t?e.offsetHeight-t.clientHeight+t.scrollHeight:e.offsetHeight}function ee(e){return{name:`commentsPlacement`,fn:({placement:t,rects:n,elements:r})=>{let i=r.reference.getBoundingClientRect(),a=window.visualViewport,o=a?.offsetTop??0,s=a?.height??document.documentElement.clientHeight,c={top:i.top-o,bottom:i.bottom-o},l=L(r.floating),u=I(c,s,l,e.current?.side??null);e.current=u,r.floating.style.setProperty(`--emdash-comments-room`,`${u.maxHeight}px`);let d=u.side===`above`?`top-end`:`bottom-end`;if(t!==d)return{reset:{placement:d}};if(u.side!==`cover`)return{data:u};let f=s-N-Math.min(l,u.maxHeight),p=Math.max(N,Math.min(c.top,f));return{y:n.reference.y+p-c.top,data:u}}}}function R(){return{text:new Map,sending:new Map}}var z=w.createContext(R());function B(e,t){return e.replace(k,(e,n)=>t[n]??e)}function V({locale:e,forms:t},n){return B(t[`=${n}`]??t[new Intl.PluralRules(e).select(n)]??t.other??``,{count:n.toLocaleString(e)})}function H(e,t){return`${e.threadsUrl}/${encodeURIComponent(t)}`}function U(e,t){return`${H(e,t)} reply`}function W(e,t){return e.name?.trim()||t}function G({quote:e}){return(0,E.jsx)(`p`,{className:`emdash-comments-quote`,dir:`auto`,title:e,children:(0,E.jsx)(`mark`,{className:`emdash-comments-quote-text`,children:e})})}function K({text:e,names:t,unknown:n}){let r=[],i=0;for(let a of e.matchAll(D))a.index>i&&r.push(e.slice(i,a.index)),r.push((0,E.jsxs)(`span`,{className:`emdash-comments-mention`,dir:`auto`,children:[`@`,t.get(a[1])??n]},a.index)),i=a.index+a[0].length;return i<e.length&&r.push(e.slice(i)),(0,E.jsx)(E.Fragment,{children:r})}function q(e){let t=new Date(e);if(Number.isNaN(t.getTime()))return``;let n=new Date,r=Math.floor((n.getTime()-t.getTime())/1e3),i=new Intl.RelativeTimeFormat(void 0,{numeric:`auto`});return r<60?i.format(0,`second`):r<3600?i.format(-Math.floor(r/60),`minute`):r<86400?i.format(-Math.floor(r/3600),`hour`):r<604800?i.format(-Math.floor(r/86400),`day`):t.toLocaleDateString(void 0,{month:`short`,day:`numeric`,year:t.getFullYear()===n.getFullYear()?void 0:`numeric`})}function J(e){let t=new Date(e);if(!Number.isNaN(t.getTime()))return t.toLocaleString(void 0,{dateStyle:`medium`,timeStyle:`short`})}function Y({label:e,submitLabel:t,failedLabel:n,draftKey:r,textareaRef:i,onSubmit:a}){let o=w.useId(),s=w.useContext(z),[c,l]=w.useState(()=>s.text.get(r)??``),[u,d]=w.useState(``),f=w.useRef(null);function p(e){l(e),e?s.text.set(r,e):s.text.delete(r)}let[h,g]=w.useState(()=>s.sending.get(r)??null),_=h!==null;w.useEffect(()=>{if(!h)return;let e=!0;return(async()=>{let t=await h.saved;e&&(g(null),t?l(e=>e===h.sent?``:e):d(n))})(),()=>{e=!1}},[h,n]);function v(e){e.preventDefault();let t=c.trim();if(!t||_)return;let n=c,i=a(t.replace(O,`<​@`)).then(()=>!0,e=>(console.error(`[emdash] Comment request failed:`,e),!1)),o={sent:n,saved:i};s.sending.set(r,o),(async()=>{let e=await i;s.sending.delete(r),e&&s.text.get(r)===n&&s.text.delete(r)})(),d(``),g(o)}return(0,E.jsxs)(`form`,{ref:f,className:`emdash-comments-form`,onSubmit:v,children:[(0,E.jsx)(`label`,{htmlFor:o,className:`emdash-inline-ui-sr-only`,children:e}),(0,E.jsxs)(`div`,{className:`emdash-comments-composer`,"data-busy":_?``:void 0,children:[(0,E.jsx)(`textarea`,{ref:i,id:o,className:`emdash-comments-textarea`,placeholder:e,readOnly:_,rows:1,dir:c?`auto`:void 0,value:c,onChange:e=>p(e.target.value),onKeyDown:e=>{e.key===`Enter`&&(e.ctrlKey||e.metaKey)&&(e.preventDefault(),f.current?.requestSubmit())}}),(0,E.jsx)(`button`,{type:`submit`,className:`emdash-comments-send`,"aria-label":t,title:t,"data-ready":c.trim()?``:void 0,disabled:_||!c.trim(),children:_?(0,E.jsx)(`span`,{className:`emdash-comments-spinner`,"aria-hidden":`true`}):(0,E.jsx)(m,{weight:`bold`,"aria-hidden":`true`})})]}),(0,E.jsx)(`p`,{className:`emdash-inline-ui-field-error`,role:`alert`,children:u})]})}function te({thread:t,options:n,textareaRef:r,onChange:i,marked:a,positioned:o,beside:s,expanded:c,onExpand:l,replying:u,onReply:d}){let{labels:f}=n,p=new Map;for(let e of t.mentions??[])p.set(e.id,W(e,f.unnamedUser));let m=H(n,t.id),[h,_]=w.useState(!1),[v,y]=w.useState(``),x=w.useRef(null),S=w.useRef(null),C=w.useRef(!1),T=n.field===null?t.anchor.field:void 0,{comments:D}=t,O=D.length>A,k=O&&!c?D.length-1-j:0;w.useEffect(()=>{a&&o&&x.current?.scrollIntoView({block:`nearest`})},[a,o]),w.useEffect(()=>{c&&C.current&&(C.current=!1,S.current?.focus())},[c]);async function M(){_(!0),y(``);try{i(await n.request(m,`PATCH`,{status:`resolved`}),`dialog`)}catch(e){console.error(`[emdash] Resolve failed:`,e),_(!1),y(f.commentActionFailed)}}function N(r,i){let a=r.author?W(r.author,f.unnamedUser):f.deletedUser;return(0,E.jsxs)(`li`,{ref:O&&i===1?S:void 0,tabIndex:O&&i===1?-1:void 0,className:`emdash-comments-comment`,children:[(0,E.jsx)(`span`,{className:`emdash-comments-avatar`,"aria-hidden":`true`,children:r.author&&(0,E.jsx)(e,{user:r.author,size:24})}),(0,E.jsxs)(`div`,{className:`emdash-comments-meta`,children:[(0,E.jsxs)(`span`,{className:`emdash-comments-byline`,children:[(0,E.jsx)(`span`,{className:`emdash-comments-author`,dir:`auto`,title:a,children:a}),(0,E.jsx)(`time`,{dateTime:r.createdAt,title:J(r.createdAt),children:(0,E.jsx)(`bdi`,{children:q(r.createdAt)})})]}),i===0&&(0,E.jsxs)(`span`,{className:`emdash-comments-thread-actions`,children:[(0,E.jsx)(`a`,{className:`emdash-comments-icon-button emdash-comments-admin`,href:`${n.adminUrl}?thread=${encodeURIComponent(t.id)}`,target:n.adminTarget,"aria-label":f.openInAdmin,title:f.openInAdmin,children:(0,E.jsx)(g,{"aria-hidden":`true`})}),t.can?.resolve&&(0,E.jsx)(`button`,{type:`button`,className:`emdash-comments-icon-button`,"aria-label":f.resolve,title:f.resolve,disabled:h,onClick:M,children:(0,E.jsx)(b,{"aria-hidden":`true`})})]})]}),r.deletedAt?(0,E.jsx)(`p`,{className:`emdash-comments-text`,"data-deleted":``,children:f.commentDeleted}):(0,E.jsx)(`p`,{className:`emdash-comments-text`,dir:`auto`,children:(0,E.jsx)(K,{text:r.body,names:p,unknown:f.unknownUser})})]},r.id)}return(0,E.jsxs)(`li`,{ref:x,className:`emdash-comments-thread`,"data-marked":a?``:void 0,children:[T&&(0,E.jsx)(`p`,{className:`emdash-comments-heading`,children:B(f.onField,{field:n.fieldLabels?.[T]??T})}),t.anchor.type===`block`&&!s&&(0,E.jsx)(`p`,{className:`emdash-comments-heading`,children:f.onBlock}),t.anchor.type===`text`&&!s&&(0,E.jsx)(G,{quote:t.anchor.quote??``}),(0,E.jsx)(`ol`,{className:`emdash-comments-list`,children:k>0?(0,E.jsxs)(E.Fragment,{children:[N(D[0],0),(0,E.jsx)(`li`,{className:`emdash-comments-more`,children:(0,E.jsx)(`button`,{type:`button`,className:`emdash-comments-text-button`,onClick:()=>{C.current=!0,l()},children:V(f.showMoreReplies,k)})}),D.slice(-2).map((e,t)=>N(e,D.length-j+t))]}):D.map((e,t)=>N(e,t))}),v&&(0,E.jsx)(`p`,{className:`emdash-inline-ui-field-error`,role:`alert`,children:v}),s||u?(0,E.jsx)(Y,{label:f.writeReply,submitLabel:f.reply,failedLabel:f.commentActionFailed,draftKey:U(n,t.id),textareaRef:r,onSubmit:async e=>{i(await n.request(`${m}/comments`,`POST`,{body:e}),t.id)}}):(0,E.jsx)(`button`,{type:`button`,className:`emdash-comments-text-button emdash-comments-reply`,onClick:d,children:f.reply})]})}function X({options:e,onDismiss:r}){let{anchor:o,labels:c}=e,[f,p]=w.useState(e.threads),[m,g]=w.useState(e.draft??null),b=!!(e.focusThreadId||e.draft),[x,S]=w.useState(()=>{if(!e.focusThreadId)return[];let t=new Set(e.threadIds??[]);return t.add(e.focusThreadId),[...t]}),C=b?f.filter(e=>x.includes(e.id)):f,[T]=w.useState(()=>new Set(C.map(e=>e.id))),D=b&&(C.length>0||m!==null),O=`${e.threadsUrl} new ${e.field??``}${m?` ${JSON.stringify(m.anchor)}`:``}`,[k,j]=w.useState(null),P=w.useContext(z),[F,I]=w.useState(()=>new Set(e.threads.filter(e=>e.comments.length<=A).map(e=>e.id))),[L,R]=w.useState(()=>{let t=new Set([...P.text.keys(),...P.sending.keys()]),n=e.threads.map(e=>e.id);return new Set(n.filter(n=>t.has(U(e,n))))}),B=w.useRef(null),V=w.useRef(e.returnFocus??o),H=w.useRef(null),W=w.useRef(new Map),G=w.useRef(null),K=w.useRef(null),q=w.useId(),{refs:J,floatingStyles:X,context:Z,isPositioned:Q,middlewareData:$}=d({open:!0,onOpenChange:e=>{e||r()},elements:{reference:o},placement:`bottom-end`,middleware:[y(M),ee(K),_({padding:N}),s()],whileElementsMounted:h}),ne=$.commentsPlacement?.side??`below`;w.useLayoutEffect(()=>{e.position&&J.setPositionReference(e.position)},[e.position,J]);let re=i(Z,{outsidePress:e=>!(e.target instanceof Node&&o.contains(e.target))}),ie=u(Z,{role:`dialog`}),{getFloatingProps:ae}=n([re,ie]),oe=t([J.setFloating,B]);w.useEffect(()=>{k!==null&&((k===`new`?H.current:W.current.get(k)??B.current)?.focus(),j(null))},[k]);function se(t,n){p(e=>{let n=e.findIndex(e=>e.id===t.id);return t.status===`open`?n===-1?[...e,t]:e.map(e=>e.id===t.id?t:e):e.filter(e=>e.id!==t.id)}),f.some(e=>e.id===t.id)||I(e=>new Set(e).add(t.id)),e.onThreadChange(t),t.status!==`open`&&(T.delete(t.id),b&&T.size===0)?r():j(n)}let ce=!!e.focusThreadId&&!e.returnFocus;return(0,E.jsx)(l,{context:Z,disabled:!Q,modal:!1,initialFocus:e.draft?H:e.focusThreadId?ce?-1:G:B,returnFocus:!ce&&V,children:(0,E.jsxs)(`div`,{ref:oe,style:{...X,...a($.transformOrigin)},className:`emdash-inline-ui-menu emdash-comments`,tabIndex:-1,"aria-labelledby":D?void 0:q,"aria-label":D?e.title:void 0,"data-emdash-comments":``,"data-beside":D?``:void 0,"data-side":ne,...ae(),children:[D?(0,E.jsx)(`button`,{type:`button`,className:`emdash-comments-icon-button emdash-comments-close`,"aria-label":c.close,title:c.close,onClick:r,children:(0,E.jsx)(v,{"aria-hidden":`true`})}):(0,E.jsxs)(`div`,{className:`emdash-comments-header`,children:[(0,E.jsx)(`h2`,{id:q,className:`emdash-comments-title`,children:e.title}),(0,E.jsx)(`button`,{type:`button`,className:`emdash-inline-ui-button`,"aria-label":c.close,title:c.close,onClick:r,children:(0,E.jsx)(v,{"aria-hidden":`true`})})]}),(0,E.jsxs)(`div`,{className:`emdash-comments-body`,children:[e.loadFailed&&(0,E.jsx)(`p`,{className:`emdash-inline-ui-field-error`,role:`alert`,children:c.commentsLoadFailed}),C.length?(0,E.jsx)(`ul`,{className:`emdash-comments-threads`,children:C.map(t=>(0,E.jsx)(te,{thread:t,options:e,onChange:se,marked:t.id===e.focusThreadId,positioned:Q,beside:D,expanded:F.has(t.id),onExpand:()=>I(e=>new Set(e).add(t.id)),replying:L.has(t.id),onReply:()=>{R(e=>new Set(e).add(t.id)),j(t.id)},textareaRef:n=>{t.id===e.focusThreadId&&(G.current=n),n?W.current.set(t.id,n):W.current.delete(t.id)}},t.id))}):e.loadFailed||b?null:(0,E.jsx)(`p`,{className:`emdash-comments-empty`,children:c.noOpenComments}),(!b||m)&&(0,E.jsx)(Y,{label:c.newComment,submitLabel:c.comment,failedLabel:c.commentActionFailed,draftKey:O,textareaRef:H,onSubmit:async t=>{let n=m?.anchor??(e.field?{type:`field`,field:e.field}:{type:`entry`}),r=await e.request(e.threadsUrl,`POST`,{anchor:n,body:t});b&&(T.add(r.id),S(e=>[...e,r.id])),se(r,b?r.id:`new`),g(null)}},O)]})]})})}function Z({current:e,drafts:t,onDismiss:n}){let r=o();return r?(0,E.jsxs)(f,{root:r,children:[(0,E.jsx)(`style`,{children:ne}),e&&(0,E.jsx)(z.Provider,{value:t,children:(0,E.jsx)(X,{options:e.options,onDismiss:()=>n(e.key)},e.key)})]}):null}function Q(){let e=document.createElement(`div`);e.style.display=`contents`,document.body.append(e);let t=(0,T.createRoot)(e),n=R(),r=null,i=0;function a(){t.render((0,E.jsx)(Z,{current:r,drafts:n,onDismiss:o}))}function o(e){let t=r;t&&t.key===e&&(r=null,a(),t.options.onClose())}return{open(e){let t=r;r={options:e,key:++i},a(),t?.options.onClose()},close(){r&&o(r.key)}}}var $=Object.assign(function(){return null},{mount:Q}),ne=`
	${c}
	@keyframes emdash-comments-in {
		from {
			opacity: 0;
			scale: 0.97;
			translate: 0 var(--emdash-comments-rise);
		}
	}
	@keyframes emdash-comments-fade-in {
		from {
			opacity: 0;
		}
	}
	@keyframes emdash-comments-spin {
		to {
			rotate: 1turn;
		}
	}
	.emdash-comments {
		--emdash-comments-edge: 16px;
		--emdash-comments-rise: -4px;
		--emdash-comments-ring: light-dark(var(--emdash-ui-brand), var(--emdash-ui-link));
		--emdash-comments-placeholder: var(--emdash-ui-subtle);
		display: flex;
		flex-direction: column;
		width: 340px;
		max-width: calc(100vw - 16px);
		max-height: var(--emdash-comments-room, 480px);
		padding: 0;
		overflow: hidden;
		/* Forced colours drop the shadow ring, and draw this border instead. */
		border: 1px solid transparent;
		animation: emdash-comments-in 160ms cubic-bezier(0.23, 1, 0.32, 1);
	}
	.emdash-comments[data-side="above"] {
		--emdash-comments-rise: 4px;
	}
	.emdash-comments[data-side="cover"] {
		--emdash-comments-rise: 0px;
	}
	.emdash-comments:focus-visible {
		outline: 2px solid var(--emdash-comments-ring);
		outline-offset: -1px;
	}
	.emdash-comments-header {
		display: flex;
		flex: none;
		align-items: center;
		justify-content: space-between;
		gap: 8px;
		padding-block: 6px;
		padding-inline: var(--emdash-comments-edge) 8px;
		border-block-end: 1px solid var(--emdash-ui-hairline);
	}
	.emdash-comments-title {
		min-width: 0;
		margin: 0;
		color: var(--emdash-ui-text);
		font-size: 14px;
		font-weight: 600;
		line-height: 20px;
		overflow-wrap: anywhere;
	}
	.emdash-comments-body {
		display: flex;
		flex-direction: column;
		gap: 12px;
		padding: 12px var(--emdash-comments-edge) var(--emdash-comments-edge);
		overflow-y: auto;
		overscroll-behavior: contain;
		/* Keeps a growing reply box's last line, send button and edge in view. */
		scroll-padding-block-end: 24px;
	}
	.emdash-comments-body > * {
		flex-shrink: 0;
	}
	.emdash-comments-threads {
		display: flex;
		flex-direction: column;
		margin: 0 calc(-1 * var(--emdash-comments-edge));
		padding: 0;
		list-style: none;
	}
	.emdash-comments-threads:first-child {
		margin-block-start: -12px;
	}
	.emdash-comments-threads:last-child {
		margin-block-end: calc(-1 * var(--emdash-comments-edge));
	}
	.emdash-comments-threads:not(:last-child) {
		border-block-end: 1px solid var(--emdash-ui-hairline);
	}
	.emdash-comments-thread {
		display: flex;
		flex-direction: column;
		gap: 16px;
		padding: 12px var(--emdash-comments-edge) var(--emdash-comments-edge);
	}
	.emdash-comments-thread + .emdash-comments-thread {
		border-block-start: 1px solid var(--emdash-ui-hairline);
	}
	.emdash-comments[data-beside] .emdash-comments-body {
		padding-block-start: var(--emdash-comments-edge);
	}
	.emdash-comments[data-beside] .emdash-comments-threads:first-child {
		margin-block-start: calc(-1 * var(--emdash-comments-edge));
	}
	/* The first row is 2px taller than its avatar at each edge. */
	.emdash-comments[data-beside] .emdash-comments-thread:first-child {
		padding-block-start: calc(var(--emdash-comments-edge) - 2px);
	}
	/* Every thread's first row, and a new comment's composer, keep the close button's column. */
	.emdash-comments[data-beside] .emdash-comments-thread-actions,
	.emdash-comments[data-beside] .emdash-comments-body > .emdash-comments-form .emdash-comments-composer {
		margin-inline-end: 29px;
	}
	.emdash-comments[data-beside] .emdash-comments-body > .emdash-inline-ui-field-error {
		padding-inline-end: 29px;
	}
	.emdash-comments-thread > :is(.emdash-comments-heading, .emdash-comments-quote) {
		margin-block-end: -4px;
	}
	.emdash-comments-thread > .emdash-comments-heading:has(+ .emdash-comments-quote) {
		margin-block-end: -12px;
	}
	.emdash-comments-heading {
		display: -webkit-box;
		margin: 0;
		overflow: hidden;
		color: var(--emdash-ui-subtle);
		font-size: 12px;
		line-height: 16px;
		overflow-wrap: anywhere;
		-webkit-box-orient: vertical;
		-webkit-line-clamp: 2;
		line-clamp: 2;
	}
	/* As wide as its text, so a quote in another direction still starts on the popover's start edge. */
	.emdash-comments-quote {
		display: -webkit-box;
		width: fit-content;
		max-width: 100%;
		align-self: flex-start;
		margin: 0;
		overflow: hidden;
		color: var(--emdash-ui-text);
		font-size: 12px;
		line-height: 16px;
		overflow-wrap: anywhere;
		-webkit-box-orient: vertical;
		-webkit-line-clamp: 2;
		line-clamp: 2;
	}
	.emdash-comments-quote-text {
		padding-inline: 1px;
		border-radius: ${r.radius};
		background: ${r.wash};
		color: inherit;
		text-decoration-line: underline;
		text-decoration-thickness: 1px;
		text-underline-offset: 3px;
		-webkit-box-decoration-break: clone;
		box-decoration-break: clone;
	}
	.emdash-comments-list {
		display: flex;
		flex-direction: column;
		gap: 16px;
		margin: 0;
		padding: 0;
		list-style: none;
	}
	.emdash-comments-comment {
		display: grid;
		grid-template-columns: 24px minmax(0, 1fr);
		align-items: start;
		gap: 2px 8px;
	}
	.emdash-comments-comment:focus-visible {
		border-radius: 4px;
		outline: 2px solid var(--emdash-comments-ring);
		outline-offset: 4px;
	}
	.emdash-comments-avatar {
		display: flex;
		width: 24px;
		height: 24px;
		margin-block-start: 2px;
		border-radius: 50%;
	}
	/* A deleted user has no avatar. */
	.emdash-comments-avatar:empty {
		background: var(--emdash-ui-tint);
	}
	.emdash-comments-meta {
		display: flex;
		min-width: 0;
		min-height: 28px;
		align-items: flex-start;
		gap: 8px;
	}
	.emdash-comments-byline {
		display: flex;
		min-width: 0;
		flex: 1;
		flex-wrap: wrap;
		align-items: baseline;
		gap: 0 6px;
		padding-block: 4px;
	}
	.emdash-comments-author {
		display: -webkit-box;
		max-width: 100%;
		overflow: hidden;
		font-weight: 500;
		overflow-wrap: anywhere;
		-webkit-box-orient: vertical;
		-webkit-line-clamp: 2;
		line-clamp: 2;
	}
	.emdash-comments-byline time {
		flex: none;
		color: var(--emdash-ui-subtle);
		font-size: 12px;
		line-height: 16px;
	}
	.emdash-comments-thread-actions {
		display: flex;
		flex: none;
		align-items: center;
		gap: 2px;
		margin-block: 1px;
		margin-inline-end: -5px;
	}
	.emdash-comments-text {
		grid-column: 2;
		margin: 0;
		white-space: pre-wrap;
		overflow-wrap: anywhere;
	}
	.emdash-comments-text[data-deleted] {
		color: var(--emdash-ui-subtle);
		font-style: italic;
	}
	/* Moves to the next line whole rather than splitting at a hyphen or space. */
	.emdash-comments-mention {
		display: inline-block;
		max-width: 100%;
		color: var(--emdash-ui-link);
		font-weight: 500;
	}
	.emdash-comments-empty {
		margin: 0;
		color: var(--emdash-ui-subtle);
	}
	/* The label starts on the comments' text edge. */
	.emdash-comments-more {
		margin-block: -6px;
		padding-inline-start: 23px;
	}
	.emdash-comments-reply {
		margin-block-start: -12px;
		margin-inline-start: 23px;
	}
	.emdash-comments-form {
		display: flex;
		flex-direction: column;
		gap: 8px;
		margin: 0;
	}
	.emdash-comments-composer {
		display: flex;
		min-width: 0;
		align-items: flex-end;
		gap: 4px;
		padding: 3px;
		padding-inline-start: 11px;
		border: 1px solid var(--emdash-ui-line);
		border-radius: 10px;
		background: var(--emdash-ui-surface);
		cursor: text;
	}
	.emdash-comments-composer:has(.emdash-comments-textarea:focus-visible) {
		box-shadow: 0 0 0 1.5px color-mix(in oklch, var(--emdash-ui-focus) 50%, transparent);
		outline: 2px solid transparent;
		outline-offset: -1px;
	}
	.emdash-inline-ui .emdash-comments-composer .emdash-comments-textarea {
		min-width: 0;
		flex: 1;
		max-height: 160px;
		padding: 4px 0;
		border: 0;
		background: transparent;
		color: var(--emdash-ui-text);
		font: inherit;
		font-size: 14px;
		line-height: 20px;
		field-sizing: content;
		resize: none;
		outline: none;
	}
	.emdash-comments-composer[data-busy] .emdash-comments-textarea {
		color: var(--emdash-ui-subtle);
	}
	.emdash-comments .emdash-comments-textarea::placeholder {
		color: var(--emdash-comments-placeholder);
		opacity: 1;
	}
	.emdash-inline-ui .emdash-comments-send,
	.emdash-inline-ui .emdash-comments-icon-button {
		display: inline-flex;
		flex: none;
		align-items: center;
		justify-content: center;
		padding: 0;
		border: 1px solid transparent;
		border-radius: 6px;
		background: transparent;
		color: var(--emdash-ui-subtle);
		cursor: pointer;
		outline: none;
		-webkit-tap-highlight-color: transparent;
	}
	.emdash-inline-ui .emdash-comments-send {
		width: 28px;
		height: 28px;
	}
	.emdash-inline-ui .emdash-comments-icon-button {
		width: 26px;
		height: 26px;
	}
	.emdash-comments-send svg,
	.emdash-comments-icon-button svg {
		width: 16px;
		height: 16px;
	}
	.emdash-comments-admin:dir(rtl) svg {
		scale: -1 1;
	}
	.emdash-inline-ui .emdash-comments-send:not(:disabled):hover,
	.emdash-inline-ui .emdash-comments-icon-button:hover {
		background: var(--emdash-ui-tint);
		color: var(--emdash-ui-text);
	}
	.emdash-inline-ui .emdash-comments-send[data-ready] {
		background: var(--emdash-ui-brand);
		color: #fff;
	}
	.emdash-inline-ui .emdash-comments-send:disabled {
		cursor: default;
	}
	.emdash-inline-ui .emdash-comments-icon-button:disabled {
		opacity: 0.5;
		cursor: default;
	}
	/* Centred on the first thread's first row, or on a new comment's composer. */
	.emdash-inline-ui .emdash-comments-close {
		position: absolute;
		z-index: 1;
		inset-block-start: 15px;
		inset-inline-end: 11px;
		background: var(--emdash-ui-surface);
	}
	.emdash-comments[data-beside]:not(:has(.emdash-comments-thread)) > .emdash-comments-close {
		inset-block-start: 21px;
	}
	.emdash-inline-ui .emdash-comments-text-button {
		display: inline-flex;
		height: 28px;
		align-self: flex-start;
		align-items: center;
		padding-inline: 8px;
		border: 1px solid transparent;
		border-radius: 6px;
		background: transparent;
		color: var(--emdash-ui-subtle);
		font-weight: 500;
		cursor: pointer;
		outline: none;
		-webkit-tap-highlight-color: transparent;
	}
	.emdash-inline-ui .emdash-comments-text-button:hover {
		background: var(--emdash-ui-tint);
		color: var(--emdash-ui-text);
	}
	.emdash-comments-spinner {
		width: 14px;
		height: 14px;
		border: 2px solid currentColor;
		border-block-start-color: transparent;
		border-radius: 50%;
		animation: emdash-comments-spin 700ms linear infinite;
	}
	.emdash-comments .emdash-inline-ui-button:focus-visible {
		box-shadow: none;
	}
	.emdash-comments
		:is(
			.emdash-inline-ui-button,
			.emdash-comments-icon-button,
			.emdash-comments-send,
			.emdash-comments-text-button
		):focus-visible {
		outline: 2px solid var(--emdash-comments-ring);
		outline-offset: 1px;
	}
	.emdash-comments .emdash-inline-ui-field-error {
		max-width: none;
		padding: 0;
	}
	.emdash-comments .emdash-inline-ui-field-error:empty {
		display: none;
	}
	@media (pointer: coarse) {
		/* iOS zooms the page into a field with smaller text. */
		.emdash-inline-ui .emdash-comments-composer .emdash-comments-textarea {
			padding-block: 6px;
			font-size: 16px;
			line-height: 24px;
		}
		.emdash-inline-ui .emdash-comments-send {
			width: 36px;
			height: 36px;
		}
		.emdash-inline-ui .emdash-comments-icon-button {
			width: 32px;
			height: 32px;
		}
		.emdash-inline-ui .emdash-comments-text-button {
			height: 32px;
		}
		.emdash-comments-body {
			scroll-padding-block-end: 26px;
		}
		.emdash-comments-thread-actions {
			margin-block: -2px;
			margin-inline-end: -8px;
		}
		.emdash-inline-ui .emdash-comments-close {
			inset-block-start: 12px;
			inset-inline-end: 8px;
		}
		.emdash-comments[data-beside]:not(:has(.emdash-comments-thread)) > .emdash-comments-close {
			inset-block-start: 22px;
		}
		.emdash-comments[data-beside] .emdash-comments-thread-actions,
		.emdash-comments[data-beside]
			.emdash-comments-body
			> .emdash-comments-form
			.emdash-comments-composer {
			margin-inline-end: 32px;
		}
		.emdash-comments[data-beside] .emdash-comments-body > .emdash-inline-ui-field-error {
			padding-inline-end: 32px;
		}
	}
	@media (prefers-reduced-motion: reduce) {
		.emdash-comments {
			animation: emdash-comments-fade-in 120ms ease-out;
		}
	}
`;export{$ as EditorialCommentsHost,Q as mountEditorialComments,I as placeCommentsPopover};