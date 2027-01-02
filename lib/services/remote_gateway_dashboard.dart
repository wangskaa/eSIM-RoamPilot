part of 'remote_gateway_service.dart';

final Uint8List _gatewayDashboardHtmlBytes = utf8.encode(_gatewayDashboardHtml);

const String _gatewayDashboardHtml = r'''<!doctype html>
<html lang="zh-CN" data-theme="titanium" data-mode="dark">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="theme-color" content="#07090E">
<title>SimPilot · Titanium Cockpit Console</title>
<style>
:root{color-scheme:dark;--bg:#07090E;--cockpit:#0D111A;--panel:#131824;--panel2:#0F141F;--elevated:#1B2233;--active:#161F38;--hero-start:#192238;--hero-end:#151E33;--fg:#F1F5F9;--muted:#94A3B8;--tertiary:#7E8CA3;--border:#232C3F;--border-sub:#19202F;--accent:#818CF8;--accent-solid:#5B55F0;--teal:#2DD4BF;--ok:#34D399;--warn:#FBBF24;--err:#F87171;--keycap:#0C1019;--keycap-b:#2A354B;--radius:18px;--radius-md:14px;--radius-sm:10px}
html[data-mode="light"]{color-scheme:light;--bg:#F3F4F8;--cockpit:#E7EAF2;--panel:#FFFFFF;--panel2:#F7F8FC;--elevated:#EFF2F8;--active:#EEF2FF;--hero-start:#F3F6FF;--hero-end:#EAF0FC;--fg:#0F172A;--muted:#475569;--tertiary:#5B6B82;--border:#DFE3EC;--border-sub:#ECEFF5;--accent:#4F46E5;--accent-solid:#4F46E5;--teal:#0F766E;--ok:#047857;--warn:#9A3412;--err:#B91C1C;--keycap:#FFFFFF;--keycap-b:#CBD5E1}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);font:14.5px/1.55 "Inter","Outfit",system-ui,-apple-system,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif;-webkit-font-smoothing:antialiased}
main{max-width:1160px;margin:0 auto;padding:max(18px,env(safe-area-inset-top)) 16px max(64px,env(safe-area-inset-bottom))}
header{display:flex;align-items:center;gap:10px;flex-wrap:wrap;padding:12px 16px;margin-bottom:16px;background:var(--panel);border:1px solid var(--border);border-radius:var(--radius)}
.logo{display:inline-flex;align-items:center;gap:10px;font-size:1.08rem;font-weight:800;letter-spacing:-.02em}
.logo-plate{display:inline-flex;align-items:center;justify-content:center;width:34px;height:34px;border-radius:9px;background:linear-gradient(135deg,#1B2233,#0A0E1A);border:1px solid rgba(129,140,248,.45);color:#818CF8;flex:0 0 auto}
html[data-mode="light"] .logo-plate{background:linear-gradient(135deg,#EEF2FF,#E0E7FF);border-color:rgba(79,70,229,.35);color:#4F46E5}
.logo-sub{display:block;font-family:"IBM Plex Mono",ui-monospace,SFMono-Regular,Menlo,monospace;font-size:.63rem;font-weight:800;letter-spacing:.1em;color:var(--accent)}
.pill{font-size:.72rem;font-weight:700;padding:4px 10px;border-radius:6px;border:1px solid var(--border);background:var(--elevated);color:var(--muted);white-space:nowrap;font-variant-numeric:tabular-nums}
.pill.ok{color:var(--ok);border-color:color-mix(in srgb,var(--ok) 30%,transparent);background:color-mix(in srgb,var(--ok) 11%,transparent)}
.pill.bad{color:var(--err);border-color:color-mix(in srgb,var(--err) 30%,transparent);background:color-mix(in srgb,var(--err) 11%,transparent)}
.pill.warn{color:var(--warn);border-color:color-mix(in srgb,var(--warn) 30%,transparent);background:color-mix(in srgb,var(--warn) 11%,transparent)}
.seg-bar{display:inline-flex;align-items:center;gap:3px;padding:3px;border-radius:12px;border:1px solid var(--border);background:var(--cockpit)}
.seg-btn{min-height:34px;padding:4px 10px;border-radius:9px;border:1px solid transparent;background:transparent;color:var(--muted);font-size:.74rem;font-weight:700;cursor:pointer}
.seg-btn.active{background:var(--panel);color:var(--accent);border-color:color-mix(in srgb,var(--accent) 36%,transparent)}
.alert-bar{position:sticky;top:10px;z-index:40;display:flex;align-items:center;gap:10px;padding:12px 14px;border-radius:var(--radius-md);border:1px solid color-mix(in srgb,var(--err) 42%,transparent);background:color-mix(in srgb,var(--err) 14%,var(--panel));color:var(--fg);margin-bottom:14px;font-size:.86rem;font-weight:600;box-shadow:0 8px 24px rgba(0,0,0,.26)}
.alert-bar.ok{border-color:color-mix(in srgb,var(--ok) 42%,transparent);background:color-mix(in srgb,var(--ok) 14%,var(--panel))}
.grid{display:grid;gap:14px;grid-template-columns:repeat(auto-fit,minmax(min(100%,310px),1fr))}
.card{background:var(--panel);border:1px solid var(--border);border-radius:var(--radius);padding:16px}
.card h2{margin:0 0 12px;font-size:.72rem;font-weight:800;letter-spacing:.09em;text-transform:uppercase;color:var(--muted);display:flex;align-items:center;justify-content:space-between}
.subpod{margin-top:12px;padding:12px;border-radius:var(--radius-md);background:var(--cockpit);border:1px solid var(--border)}
.kv{display:flex;justify-content:space-between;align-items:center;gap:12px;padding:7px 0;border-bottom:1px solid var(--border-sub);font-size:.88rem;font-variant-numeric:tabular-nums}
.kv:last-child{border-bottom:0}
.kv span:first-child{color:var(--muted);flex-shrink:0}
.kv b{font-weight:600;text-align:right;font-variant-numeric:tabular-nums;min-width:0;overflow-wrap:anywhere}
.mono{font-family:"IBM Plex Mono",ui-monospace,SFMono-Regular,Menlo,monospace;font-size:.8rem;font-variant-numeric:tabular-nums}
button{display:inline-flex;align-items:center;justify-content:center;gap:6px;font:inherit;font-size:.83rem;font-weight:700;min-height:44px;border-radius:var(--radius-sm);border:1px solid var(--border);background:var(--elevated);color:var(--fg);padding:8px 13px;cursor:pointer;transition:border-color .15s,background .15s}
button:hover:not(:disabled){border-color:var(--accent)}
button.primary{background:var(--accent-solid);border-color:var(--accent-solid);color:#fff}
button.tonal{background:color-mix(in srgb,var(--accent) 12%,var(--elevated));border-color:color-mix(in srgb,var(--accent) 36%,transparent);color:var(--fg)}
button.danger{background:color-mix(in srgb,var(--err) 10%,var(--elevated));border-color:color-mix(in srgb,var(--err) 34%,transparent);color:var(--err)}
button:disabled{opacity:.45;cursor:not-allowed}
input,select{font:inherit;font-size:.88rem;width:100%;min-height:44px;border-radius:var(--radius-sm);border:1px solid var(--border);background:var(--cockpit);color:var(--fg);padding:9px 11px;font-variant-numeric:tabular-nums}
input:focus,select:focus{outline:none;border-color:var(--accent-solid)}
label{display:block;font-size:.73rem;font-weight:700;color:var(--muted);margin:10px 0 5px}
.form-split{display:grid;gap:10px}
.form-split.r64-36{grid-template-columns:64fr 36fr}
.form-split.r50-50{grid-template-columns:1fr 1fr}
.form-split.r72-28{grid-template-columns:72fr 28fr}
@media (max-width:460px){.form-split.r64-36,.form-split.r72-28{grid-template-columns:1fr}}
.row{display:flex;gap:8px;flex-wrap:wrap;margin-top:10px}
.signal{display:inline-flex;align-items:flex-end;gap:2px;height:13px}
.signal i{width:3px;border-radius:1px;background:var(--border)}
.signal i.on{background:var(--ok)}
.nvram-bar{display:inline-flex;align-items:center;gap:2px;vertical-align:middle;margin-right:6px}
.nvram-bar i{width:4.5px;height:9px;border-radius:2px;background:var(--border)}
.nvram-bar i.on{background:var(--muted)}
.nvram-bar.warn i.on{background:var(--warn)}
.nvram-bar.bad i.on{background:var(--err)}
.big{font-size:1.32rem;font-weight:800;letter-spacing:-.02em;font-variant-numeric:tabular-nums}
.profile{display:flex;align-items:center;gap:12px;padding:13px 14px;border:1px solid var(--border);border-radius:var(--radius-md);background:var(--cockpit);margin-bottom:10px;position:relative}
.profile:last-child{margin-bottom:0}
.profile.active{background:linear-gradient(135deg,var(--hero-start),var(--panel) 54%,var(--hero-end));border-color:var(--accent-solid);border-width:1.4px}
.iso-badge{display:inline-flex;align-items:center;justify-content:center;min-width:36px;height:22px;padding:0 6px;border-radius:6px;border:1px solid var(--border);background:var(--elevated);color:var(--muted);font-family:"IBM Plex Mono",ui-monospace,monospace;font-size:.7rem;font-weight:800;letter-spacing:.05em}
.profile .meta{flex:1;min-width:0}
.profile .meta div{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-weight:700}
.profile .meta small{color:var(--muted);font-size:.74rem}
.profile .acts{display:flex;gap:6px;flex-wrap:wrap;justify-content:flex-end}
@media (max-width:560px){.profile{flex-wrap:wrap}.profile .acts{width:100%;justify-content:flex-start;margin-top:4px}}
.msg{padding:13px;border-radius:var(--radius-md);background:var(--cockpit);border:1px solid var(--border);margin-bottom:10px}
.msg .top{display:flex;justify-content:space-between;gap:8px;flex-wrap:wrap;font-size:.74rem;color:var(--muted);margin-bottom:6px;font-variant-numeric:tabular-nums}
.msg .body{font-size:.87rem;overflow-wrap:anywhere;white-space:pre-wrap}
.otp-cabin{margin-top:9px;padding:10px 12px;border-radius:var(--radius-sm);background:var(--panel);border:1px solid var(--border)}
.otp-row{display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap}
.keycaps{display:inline-flex;align-items:center;gap:4px;flex-wrap:wrap}
.keycap-prefix{display:inline-flex;align-items:center;justify-content:center;height:36px;padding:0 8px;border-radius:8px;background:var(--active);border:1px solid var(--accent-solid);font-family:"IBM Plex Mono",ui-monospace,monospace;font-weight:800;font-size:.88rem;color:var(--accent);font-variant-numeric:tabular-nums;letter-spacing:0}
.keycap{display:inline-flex;align-items:center;justify-content:center;width:30px;height:36px;border-radius:8px;background:var(--keycap);border:1px solid var(--keycap-b);box-shadow:0 2px 0 rgba(0,0,0,.22);font-family:"IBM Plex Mono",ui-monospace,monospace;font-weight:800;font-size:.96rem;color:var(--accent);font-variant-numeric:tabular-nums;letter-spacing:0}
.decay-meta{display:flex;justify-content:space-between;font-size:.7rem;color:var(--muted);margin-top:7px;font-variant-numeric:tabular-nums}
.decay{margin-top:4px;height:4px;border-radius:99px;background:var(--border);overflow:hidden}
.decay>i{display:block;height:100%;background:var(--ok)}
.ico{width:15px;height:15px;stroke:currentColor;stroke-width:1.75;fill:none;stroke-linecap:round;stroke-linejoin:round;flex:0 0 auto}
.hide{display:none!important}
.muted{color:var(--muted);font-size:.81rem}
@media (prefers-reduced-motion:reduce){*,*::before,*::after{animation:none!important;transition:none!important}}
</style>
</head>
<body>
<main>
<header>
  <div class="logo">
    <span class="logo-plate" aria-hidden="true">
      <svg class="ico" style="width:19px;height:19px" viewBox="0 0 24 24"><path d="M7 3h7l5 5v11a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z"/><path d="M16 9l-6 3 2.5 1 1 2.5L16 9z" fill="currentColor"/></svg>
    </span>
    <div>
      <span>SimPilot</span>
      <span class="logo-sub">TITANIUM COCKPIT</span>
    </div>
  </div>
  <span id="gwPill" class="pill">连接中…</span>
  <span id="guardPill" class="pill hide">流量卫士</span>
  <span id="proxyPill" class="pill hide">代理</span>
  <span id="locPill" class="pill hide">定位</span>
  <span style="flex:1"></span>
  <div class="seg-bar" role="group" aria-label="钛金座舱明暗双模切换">
    <button type="button" class="seg-btn" data-set-mode="auto">跟随系统</button>
    <button type="button" class="seg-btn" data-set-mode="light">陶瓷白钛</button>
    <button type="button" class="seg-btn active" data-set-mode="dark">黑曜暗钛</button>
  </div>
  <button id="refresh"><svg class="ico" viewBox="0 0 24 24" aria-hidden="true"><path d="M21 12a9 9 0 1 1-2.64-6.36"/><path d="M21 3v6h-6"/></svg>刷新</button>
</header>

<div id="alertBar" class="alert-bar hide" role="alert"></div>

<div id="login" class="card" style="max-width:480px;margin:28px auto">
  <h2>网关鉴权 · BEARER TOKEN</h2>
  <label for="token">网关访问令牌</label>
  <input id="token" type="password" placeholder="粘贴 43 位 Bearer Token" autocomplete="current-password">
  <div class="row"><button class="primary" id="loginBtn" style="width:100%">进入钛金座舱控制台</button></div>
  <p class="muted" style="margin:10px 0 0">令牌仅驻留于当前浏览器标签页 sessionStorage，关闭标签页自动销毁。</p>
</div>

<div id="app" class="hide">
  <div class="grid">
    <div class="card"><h2>当前接码会话</h2><div id="sessionBox"></div></div>
    <div class="card"><h2>基带与芯片遥测</h2><div id="deviceBox"></div></div>
    <div class="card"><h2>流量卫士</h2><div id="guardBox"></div></div>
    <div class="card"><h2>代理联动 (FlClash / Mihomo)</h2><div id="proxyBox"></div></div>
    <div class="card"><h2>虚拟定位协同</h2><div id="locationBox"></div></div>
  </div>

  <div class="card" style="margin-top:14px">
    <h2>eSIM Profile 矩阵</h2>
    <div id="profilesBox"></div>
  </div>

  <div class="grid" style="margin-top:14px">
    <div class="card"><h2>短信与立体键帽验证码舱</h2><div id="smsBox"></div></div>
    <div class="card"><h2>卡片运维 · 二步安全删卡与下卡</h2><div id="advancedBox"></div></div>
  </div>
</div>
</main>
<script>
const $=(s,r=document)=>r.querySelector(s);
const KEYWORDS=[[/(?:^|[^a-z])(us|usa|america)(?:[^a-z]|$)|美国|美卡|saily|t-mobile|verizon|at&t|洛杉矶|硅谷|纽约/i,'US'],[/hong\s*kong|香港|港卡|csl|clubsim|(?<![a-z])hk(?![a-z])/i,'HK'],[/taiwan|台湾|中華|中华|(?<![a-z])tw(?![a-z])/i,'TW'],[/japan|日本|docomo|softbank|(?<![a-z])jp(?![a-z])/i,'JP'],[/singapore|新加坡|(?<![a-z])sg(?![a-z])/i,'SG'],[/estonia|爱沙尼亚|乌龟|elisa|\+372\b/i,'EE'],[/united\s*kingdom|britain|英国|voxi|giffgaff|vodafone|(?<![a-z])(uk|gb|ee)(?![a-z])/i,'GB'],[/germany|德国|telekom|(?<![a-z])de(?![a-z])/i,'DE'],[/canada|加拿大|(?<![a-z])ca(?![a-z])/i,'CA'],[/australia|澳洲|澳大利亚|(?<![a-z])au(?![a-z])/i,'AU'],[/france|法国|(?<![a-z])fr(?![a-z])/i,'FR'],[/korea|韩国|(?<![a-z])kr(?![a-z])/i,'KR'],[/netherlands|荷兰|(?<![a-z])nl(?![a-z])/i,'NL'],[/thailand|泰国|(?<![a-z])th(?![a-z])/i,'TH'],[/malaysia|马来|(?<![a-z])my(?![a-z])/i,'MY'],[/philippines|菲律宾|(?<![a-z])ph(?![a-z])/i,'PH'],[/vietnam|越南|(?<![a-z])vn(?![a-z])/i,'VN'],[/中国|china|(?<![a-z])cn(?![a-z])/i,'CN']];
const PREFIX={'204':'NL','208':'FR','214':'ES','222':'IT','228':'CH','232':'AT','234':'GB','235':'GB','238':'DK','240':'SE','242':'NO','244':'FI','248':'EE','250':'RU','255':'UA','262':'DE','268':'PT','272':'IE','274':'IS','276':'AL','278':'MT','280':'CY','282':'GE','286':'TR','302':'CA','310':'US','311':'US','312':'US','313':'US','314':'US','315':'US','316':'US','334':'MX','404':'IN','405':'IN','406':'IN','410':'PK','413':'LK','414':'MM','415':'LB','416':'JO','417':'SY','418':'IQ','419':'KW','420':'SA','421':'YE','422':'OM','424':'AE','425':'IL','426':'BH','427':'QA','428':'MN','429':'NP','430':'AE','431':'AE','432':'IR','440':'JP','441':'JP','450':'KR','452':'VN','454':'HK','455':'MO','456':'KH','457':'LA','460':'CN','461':'CN','466':'TW','470':'BD','502':'MY','505':'AU','510':'ID','515':'PH','520':'TH','525':'SG','530':'NZ'};
const S={token:sessionStorage.getItem('roampilot_token')||sessionStorage.getItem('nexus_token')||'',data:null,timer:null,busy:false,proxyCfg:null,activeReaderKey:null,selectedProfileId:'',pendingDeleteToken:'',pendingDeleteProfileId:'',pendingDeleteTargetLabel:'',deleteReqSeq:0};
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const mql=window.matchMedia?window.matchMedia('(prefers-color-scheme: light)'):null;
function applyTitaniumMode(pref){
  const p=['auto','light','dark'].includes(pref)?pref:'dark';
  const resolved=p==='auto'?(mql&&mql.matches?'light':'dark'):p;
  document.documentElement.dataset.mode=resolved;
  const meta=document.querySelector('meta[name="theme-color"]');
  if(meta)meta.setAttribute('content',resolved==='light'?'#F3F4F8':'#07090E');
  document.querySelectorAll('[data-set-mode]').forEach(b=>b.classList.toggle('active',b.dataset.setMode===p));
  try{localStorage.setItem('roampilot_titanium_mode',p)}catch(_){}
}
(()=>{try{applyTitaniumMode(localStorage.getItem('roampilot_titanium_mode')||'dark')}catch(_){applyTitaniumMode('dark')}})();
if(mql&&mql.addEventListener)mql.addEventListener('change',()=>{try{if((localStorage.getItem('roampilot_titanium_mode')||'auto')==='auto')applyTitaniumMode('auto')}catch(_){}});
document.querySelectorAll('[data-set-mode]').forEach(b=>b.addEventListener('click',()=>applyTitaniumMode(b.dataset.setMode)));
function showNotice(msg,isErr){
  const bar=$('#alertBar');if(!bar)return;
  bar.textContent=msg;
  bar.className='alert-bar'+(isErr?'':' ok');
  if(!isErr){clearTimeout(bar._h);bar._h=setTimeout(()=>bar.classList.add('hide'),3600)}
}
const ERR_MAP={unauthorized:'鉴权失败或令牌已失效，请重新输入 Bearer Token',reader_busy:'读卡器通道正被 Wi-Fi 通话或前台卡务占用，请先断开 VoWiFi 或稍后重试',omapi_session_corrupted:'OMAPI 安全保护锁已激活，请在手机 App 内解锁重连或重启手机',omapi_permission_denied:'当前选中卡槽无 ARA-M 访问权限（可能选到了普通实体 SIM 卡槽），请切换至 eUICC 卡槽',reader_unavailable:'eUICC 读卡器暂未就绪或芯片正在切卡复位中，请稍候重试',channel_open_failed:'逻辑通道打开失败（芯片可能正在复位中），请稍候数秒重试',euicc_not_supported:'当前卡槽卡片不支持 eUICC ISD-R 应用，请切换至 eUICC 卡槽',waiting_for_baseband:'上一次切卡仍在等待基带驻网，请稍后再试',profile_switch_cooldown:'eUICC 芯片复位冷却中，请间隔 15 秒后再切卡',switch_in_progress:'已有切卡任务正在执行，请稍候',exactly_one_profile_must_be_enabled:'芯片内必须且只能有一张 Profile 处于激活状态',profile_not_found:'未找到目标 Profile，请刷新页面后重试',no_profiles:'当前读卡通道内无可用 eSIM 配置',reader_not_selected:'尚未选定读卡器通道，请先切换读卡器',reader_not_found:'未找到指定读卡器通道，请刷新通道列表',gateway_stopped:'手机网关服务未启动',activation_code_required:'请先填写 LPA:1$ 激活码',invalid_controller_url:'控制器地址必须为本机回路地址 (127.0.0.1 / localhost)',custom_rules_too_large:'自定义代理规则数量超出上限',invalid_custom_rules:'自定义代理规则格式无效',invalid_dwell_seconds:'保号驻留时长参数无效',subscription_not_found:'当前未检测到可锁定的活动 SIM 订阅',vowifi_not_ready:'VoWiFi 引擎尚未就绪或未完成 IMS 注册',ledger_not_found:'该卡片尚未建立保号台账记录',cannot_delete_active_profile:'无法删除当前驻网中的卡片，请先切换至其它卡片',cannot_delete_default_profile:'无法删除默认主卡，请先将主卡改绑到其它卡片',delete_target_mismatch:'删除令牌与当前选中 Profile 不匹配，已拒绝删除',invalid_delete_token:'删除确认令牌不匹配',delete_token_expired:'删除确认令牌已过期，请重新申请',profile_alias_ambiguous_use_iccid:'存在同名或同尾号卡片，请在下拉框按具体卡片选择',no_active_profile_to_revert:'当前没有正在进行的临时切卡会话',default_profile_reader_mismatch:'默认主卡位于其它读卡通道，请先切回对应通道',keepalive_restore_failed:'保号完成后回切主卡失败，请手动检查当前驻网卡',injection_failed:'虚拟定位注入失败，请确认已开启模拟位置权限',coordinates_required:'请填写完整的经纬度坐标',latitude_out_of_range:'纬度超出有效范围 (-90 ~ 90)',longitude_out_of_range:'经度超出有效范围 (-180 ~ 180)',alias_required:'卡片名称不能为空',profile_required:'请先选择目标卡片',token_required:'缺少鉴权或确认令牌',invalid_token:'令牌格式无效',invalid_endpoint:'推送端点地址格式无效',request_timeout:'请求处理超时，请稍后重试',request_too_large:'请求体过大，已被网关拦截'};
function explainErr(raw,detail){const code=String(raw||'').trim();if(ERR_MAP[code])return ERR_MAP[code];return detail?(code+' · '+detail):code}
function extractOtpJs(body){
  const t=String(body||'').trim();if(!t)return '';
  const norm=v=>(v&&v.length>2&&v[1]==='-'&&(v.charCodeAt(0)<65||v.charCodeAt(0)>90))?v.slice(2):v;
  const kw=t.match(/(?:验证码|驗證碼|动态码|校验码|安全码|认证码|確認コード|認証コード|코드|(?<![A-Za-z])(?:verification\s*code|security\s*code|auth(?:entication)?\s*code|confirmation\s*code|login\s*code|one-time\s*password|passcode|otp|pin|code)\b)[^\d\r\n]{0,20}?((?:(?<![A-Za-z])[A-Z]-)?[0-9]{4,8})(?![0-9])/i);
  if(kw&&kw[1])return norm(kw[1]);
  const pf=t.match(/\b([A-Z]-[0-9]{4,8})\b/);
  if(pf&&pf[1])return pf[1];
  const curPre=/(?:[¥￥$€£₩#]|尾号|尾號|ending\s+in|(?:\b(?:RMB|USD|CNY|HKD|GBP|EUR|TWD|JPY|SGD|NT\$)))\s*$/i;
  const curSuf=/^\s*(?:元|圆|块|角|分|\b(?:RMB|USD|CNY|HKD|GBP|EUR|TWD|JPY|SGD)\b)/i;
  const all=[...t.matchAll(/(?<![0-9+¥￥$€£₩#.-])([0-9]{4,8})(?![0-9%元圆块角分]|\.[0-9])/g)].filter(m=>!curPre.test(t.slice(0,m.index))&&!curSuf.test(t.slice(m.index+m[0].length))).map(m=>m[1]).filter(c=>!(c.length===4&&+c>=1990&&+c<=2035));
  return all.find(c=>c.length===6)||all[0]||'';
}
function stripOtpTag(v){const s=String(v||'').trim();return /^[A-Za-z]-[0-9]+$/.test(s)?s.slice(2):s}
async function api(path,method='GET',body){
  const res=await fetch(path,{method,headers:{Authorization:'Bearer '+S.token,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
  const text=await res.text();
  let data={};try{data=text?JSON.parse(text):{}}catch(_){data={raw:text}}
  if(!res.ok){const err=new Error(explainErr(data.error||('HTTP '+res.status),data.detail));err.code=data.error||('HTTP_'+res.status);throw err}
  return data;
}
const ITU_PREFIX=[['89852','HK'],['89853','MO'],['89886','TW'],['89372','EE'],['89995','GE'],['89351','PT'],['89353','IE'],['89358','FI'],['89971','AE'],['89882','INTL'],['89883','INTL'],['8944','GB'],['8965','SG'],['8948','PL'],['8949','DE'],['8981','JP'],['8982','KR'],['8963','PH'],['8986','CN'],['8966','TH'],['8960','MY'],['8984','VN'],['8962','ID'],['8961','AU'],['8964','NZ'],['8933','FR'],['8931','NL'],['8934','ES'],['8939','IT'],['8941','CH'],['8943','AT'],['8901','US']];
function countryOf(alias,prefix){
  const p=String(prefix||'').trim();
  for(const[k,code]of ITU_PREFIX)if(p.startsWith(k))return code;
  if(p&&PREFIX[p])return PREFIX[p];
  for(const[re,code]of KEYWORDS)if(re.test(alias||''))return code;
  return 'INTL';
}
function isoBadge(alias,prefix){return '<span class="iso-badge">'+esc(countryOf(alias,prefix))+'</span>'}
function signalBars(dbm){const n=dbm==null?0:dbm>=-70?4:dbm>=-85?3:dbm>=-100?2:dbm>=-110?1:0;return '<span class="signal" aria-hidden="true">'+[3,6,9,12].map((h,i)=>'<i class="'+(i<n?'on':'')+'" style="height:'+h+'px"></i>').join('')+'</span>'}
function nvramSegs(bytes){
  const ref=512*1024,denom=Math.max(ref,bytes||0),ratio=denom<=0?0:Math.min(1,Math.max(0,(bytes||0)/denom));
  const lit=(bytes||0)<=0?0:Math.max(1,Math.min(12,Math.round(ratio*12)));
  const cls=ratio<.18?'bad':(ratio<.35?'warn':'');
  return '<span class="nvram-bar '+cls+'" aria-hidden="true">'+Array.from({length:12},(_,i)=>'<i class="'+(i<lit?'on':'')+'"></i>').join('')+'</span>';
}
function fmtEpoch(ms){if(!ms)return '—';const d=new Date(ms);const p=n=>String(n).padStart(2,'0');return p(d.getMonth()+1)+'-'+p(d.getDate())+' '+p(d.getHours())+':'+p(d.getMinutes())}
function fmtRemain(sec){if(sec==null)return null;const s=Math.max(0,sec|0);const m=Math.floor(s/60);return String(m).padStart(2,'0')+':'+String(s%60).padStart(2,'0')}
function profileIdOf(p,i){return (p&&(p.id||p.iccid))?String(p.id||p.iccid):String(i+1)}
function renderKeycaps(otp,receivedMs){
  const raw=String(otp||'').trim();
  const copyDigits=stripOtpTag(raw);
  const dash=raw.indexOf('-');
  let prefixHtml='',digitsStr=raw;
  if(dash>0&&dash<raw.length-1){prefixHtml='<span class="keycap-prefix">'+esc(raw.slice(0,dash+1))+'</span>';digitsStr=raw.slice(dash+1)}
  const digits=[...digitsStr];
  const half=digits.length>=4?Math.ceil(digits.length/2):digits.length;
  const caps=prefixHtml+digits.map((ch,idx)=>(idx===half&&digits.length>=4?'<span class="muted" style="padding:0 2px;font-weight:800">•</span>':'')+'<span class="keycap">'+esc(ch)+'</span>').join('');
  const remMs=receivedMs?Math.max(0,600000-Math.max(0,Date.now()-receivedMs)):600000;
  const remainRatio=Math.max(0,Math.min(1,remMs/600000));
  const remSec=Math.ceil(remMs/1000);
  const remLabel=remMs<=0?'已超 10m 有效期':('鲜活余量 '+String(Math.floor(remSec/60)).padStart(2,'0')+':'+String(remSec%60).padStart(2,'0'));
  const barColor=remMs<=0?'var(--muted)':(remainRatio<.35?'var(--warn)':'var(--ok)');
  return '<div class="otp-cabin"><div class="otp-row"><div class="keycaps">'+caps+'</div><button type="button" class="primary" data-act="copyOtp" data-otp="'+esc(copyDigits)+'">复制验证码 '+esc(copyDigits)+'</button></div><div class="decay-meta"><span>10m 鲜活度</span><span>'+remLabel+'</span></div><div class="decay"><i style="width:'+Math.round(remainRatio*100)+'%;background:'+barColor+'"></i></div></div>';
}
function clearPendingDeleteUi(){
  S.pendingDeleteToken='';
  S.pendingDeleteProfileId='';
  S.pendingDeleteTargetLabel='';
  const tk=$('#aToken');if(tk)tk.value='';
  const hint=$('#aDeleteHint');if(hint)hint.textContent='';
}
function syncPendingDeleteHint(){
  const hint=$('#aDeleteHint');if(!hint)return;
  hint.textContent=S.pendingDeleteToken?('安全提示：当前删除令牌仅绑定 '+(S.pendingDeleteTargetLabel||S.pendingDeleteProfileId)):'';
}

function render(){
  const snap={};
  ['pUrl','pSecret','pGroup','locLat','locLng','locName','aProfile','aAlias','aToken','aAc','aCc','aReader'].forEach(id=>{const el=$('#'+id);if(el)snap[id]=el.value});
  const focusId=document.activeElement&&document.activeElement.id;
  const d=S.data||{},st=d.status||{},session=st.session,network=st.network,device=st.device,card=st.card,proxy=st.proxy,guard=st.dataGuard,loc=st.location;
  $('#gwPill').textContent=st.gateway==='running'?'网关在线':'网关已停止';
  $('#gwPill').className='pill '+(st.gateway==='running'?'ok':'bad');
  if(guard){$('#guardPill').classList.remove('hide');$('#guardPill').textContent=guard.enabled?(guard.enforced?'流量卫士 · 已锁定':'流量卫士 · 待命'):'流量卫士 · 关';$('#guardPill').className='pill '+(guard.enabled?(guard.enforced?'ok':'warn'):'')}
  if(proxy){$('#proxyPill').classList.remove('hide');$('#proxyPill').textContent='代理 · '+(proxy.enabled?(proxy.currentNode||'已联动'):'独立');$('#proxyPill').className='pill'}
  if(loc){$('#locPill').classList.remove('hide');$('#locPill').textContent='定位 · '+(loc.injecting?(loc.label||'注入中'):'真实');$('#locPill').className='pill'}

  const sb=[];
  if(session){
    const stateText=session.state==='waiting_for_service'?'基带搜网握手中':session.state==='ready'?'临时接码就绪':'切换中';
    sb.push('<div class="big">'+esc(session.target||'—')+'</div>');
    sb.push('<div class="kv"><span>状态</span><b>'+stateText+'</b></div>');
    if(session.returnTo)sb.push('<div class="kv"><span>回滚主卡</span><b>'+esc(session.returnTo)+'</b></div>');
    const rem=fmtRemain(session.remainingSeconds);
    if(rem)sb.push('<div class="kv"><span>倒计时</span><b class="mono">'+rem+' 后自动回主卡</b></div>');
    else sb.push('<div class="kv"><span>会话模式</span><b>持久驻留</b></div>');
  }else{
    sb.push('<div class="big">主卡常驻待命</div>');
    sb.push('<div class="muted" style="margin-top:4px;margin-bottom:6px">当前无 5 分钟临时接码会话。</div>');
  }
  if(st.defaultProfile)sb.push('<div class="kv"><span>默认主卡</span><b>'+esc(st.defaultProfile)+'</b></div>');
  if(st.keepAliveCount!=null)sb.push('<div class="kv"><span>自动保号规则</span><b>'+st.keepAliveCount+' 条</b></div>');
  sb.push('<div class="row"><button data-act="back" class="primary">切回默认主卡</button><button data-act="default">设当前为主卡</button><button data-act="kick">重搜基站</button><button data-act="retry">补发未送达</button></div>');
  $('#sessionBox').innerHTML=sb.join('');

  const db=[];
  db.push('<div class="kv"><span>监听范围</span><b>'+(st.allowLanHttp?'局域网明文已开放':'仅本机 / Tailscale')+'</b></div>');
  if(st.heartbeatIntervalSeconds!=null)db.push('<div class="kv"><span>心跳节流</span><b class="mono">'+(st.heartbeatIntervalSeconds>=300?'蜂窝省流 5m':'实时 60s')+'</b></div>');
  if(device&&device.batteryPercent!=null){
    db.push('<div class="kv"><span>宿主电量</span><b>'+device.batteryPercent+'% · '+(device.charging?'充电中':'电池供电')+'</b></div>');
    if(device.temperatureCelsius!=null)db.push('<div class="kv"><span>机身温度</span><b class="mono">'+Number(device.temperatureCelsius).toFixed(1)+' °C</b></div>');
    if(device.networkType)db.push('<div class="kv"><span>回传网络</span><b>'+esc(device.networkType)+'</b></div>');
  }
  if(network){
    db.push('<div class="kv"><span>SIM 槽位</span><b>SIM '+(network.slot||'?')+'</b></div>');
    db.push('<div class="kv"><span>语音驻网</span><b>'+esc(network.registration||'—')+(network.roaming?' · 漫游':'')+'</b></div>');
    if(network.carrier)db.push('<div class="kv"><span>驻留运营商</span><b>'+esc(network.carrier)+'</b></div>');
    if(network.signalDbm!=null)db.push('<div class="kv"><span>射频信号</span><b class="mono">'+signalBars(network.signalDbm)+' '+network.signalDbm+' dBm</b></div>');
  }else{
    db.push('<div class="muted">暂无活动订阅或正在搜网。</div>');
  }
  if(card&&card.eid)db.push('<div class="kv"><span>芯片 EID</span><b class="mono">'+esc(card.eid)+'</b></div>');
  if(card&&card.freeNonVolatileMemoryBytes!=null)db.push('<div class="kv"><span>剩余 NVRAM</span><b class="mono">'+nvramSegs(card.freeNonVolatileMemoryBytes)+(card.freeNonVolatileMemoryBytes/1024).toFixed(1)+' KB</b></div>');
  if(st.selectedReader)db.push('<div class="kv"><span>读卡通道</span><b>'+esc(st.selectedReader+(st.selectedChip?(' · '+st.selectedChip):''))+'</b></div>');
  $('#deviceBox').innerHTML=db.join('')||'<div class="muted">无数据</div>';

  const gb=[];const caps=(d.dataGuard&&d.dataGuard.capabilities)||{};
  if(guard){
    gb.push('<div class="kv"><span>防护开关</span><b>'+(guard.enabled?'已启用':'已关闭')+'</b></div>');
    gb.push('<div class="kv"><span>会话锁定</span><b>'+(guard.enforced?'移动数据已锁定关闭':'未强制')+'</b></div>');
    gb.push('<div class="kv"><span>回滚还原</span><b>'+(guard.restoreOnRevert?'开启':'关闭')+'</b></div>');
  }
  gb.push('<div class="kv"><span>MODIFY_PHONE_STATE</span><b>'+(caps.modifyPhoneState?'可用':'不可用')+'</b></div>');
  gb.push('<div class="kv"><span>Root su</span><b>'+(caps.root?'可用':'不可用')+'</b></div>');
  if(!caps.canEnforce)gb.push('<div class="muted" style="margin-top:8px;color:var(--warn)">当前环境无自动断流权限，漫游切卡前请手动关闭系统数据漫游。</div>');
  const subs=(d.dataGuard&&d.dataGuard.subscriptions)||[];
  subs.forEach(s=>{gb.push('<div class="kv"><span>SIM '+(s.slotIndex+1)+' 数据</span><b>'+(s.dataEnabled==null?'未知':(s.dataEnabled?'开启':'关闭'))+(s.roamingEnabled?' · 漫游开启':'')+'</b></div>')});
  gb.push('<div class="row"><button data-act="guardToggle" class="'+(guard&&guard.enabled?'':'primary')+'">'+(guard&&guard.enabled?'关闭流量卫士':'启用流量卫士')+'</button><button data-act="guardApply" '+(caps.canEnforce?'':'disabled')+'>立即锁定当前卡</button></div>');
  $('#guardBox').innerHTML=gb.join('');

  const pb=[];
  if(proxy){
    pb.push('<div class="kv"><span>自动联动</span><b>'+(proxy.enabled?'已启用':'未启用')+'</b></div>');
    pb.push('<div class="kv"><span>当前出口节点</span><b>'+esc(proxy.currentNode||'—')+'</b></div>');
    if(proxy.snapshotNode)pb.push('<div class="kv"><span>切卡前快照</span><b>'+esc(proxy.snapshotNode)+'</b></div>');
  }
  const cfg=S.proxyCfg||{};
  pb.push('<div class="form-split r64-36"><div><label for="pUrl">控制器地址</label><input id="pUrl" class="mono" value="'+esc(cfg.controllerUrl||proxy&&proxy.controllerUrl||'http://127.0.0.1:9090')+'"></div><div><label for="pGroup">策略组</label><input id="pGroup" class="mono" value="'+esc(cfg.targetGroup||proxy&&proxy.targetGroup||'PROXY')+'"></div></div>');
  pb.push('<label for="pSecret">鉴权密钥 Secret（留空不修改）</label><input id="pSecret" type="password" placeholder="••••••">');
  pb.push('<div class="row"><button data-act="proxySave" class="primary">保存并启用</button><button data-act="proxyToggle">'+(proxy&&proxy.enabled?'关闭联动':'开启联动')+'</button><button data-act="proxyTest">测试连接</button></div>');
  $('#proxyBox').innerHTML=pb.join('');

  const lb=[];
  if(loc){
    lb.push('<div class="kv"><span>注入状态</span><b>'+(loc.injecting?'正在注入':'未注入')+'</b></div>');
    if(loc.injecting&&loc.latitude!=null&&loc.longitude!=null){
      lb.push('<div class="kv"><span>当前坐标</span><b class="mono">'+(+loc.latitude).toFixed(5)+', '+(+loc.longitude).toFixed(5)+'</b></div>');
    }
    if(loc.label)lb.push('<div class="kv"><span>地点标签</span><b>'+esc(loc.label)+'</b></div>');
    const prov=(loc.providers&&loc.providers.length)?loc.providers.join(' / '):'无（未激活测试 Provider）';
    lb.push('<div class="kv"><span>生效通道</span><b>'+esc(prov)+'</b></div>');
    lb.push('<div class="kv"><span>权限状态</span><b>'+(loc.isMockApp?'系统已授权':'系统未授权')+' · '+(loc.isShizukuAvailable?'Shizuku 可用':'Shizuku 不可用')+'</b></div>');
    lb.push('<div class="kv"><span>切卡自动注入</span><b>'+(loc.linkageEnabled?'开启':'关闭')+'</b></div>');
  }else{
    lb.push('<div class="muted">暂无定位状态。</div>');
  }
  lb.push('<div class="form-split r50-50"><div><label for="locLat">纬度 Latitude</label><input id="locLat" class="mono" inputmode="decimal" placeholder="22.3193"></div><div><label for="locLng">经度 Longitude</label><input id="locLng" class="mono" inputmode="decimal" placeholder="114.1694"></div></div>');
  lb.push('<label for="locName">代表城市 / 地点备注</label><input id="locName" placeholder="香港尖沙咀">');
  lb.push('<div class="row"><button data-act="locApply" class="primary">注入此坐标</button><button data-act="locStop" '+(loc&&loc.injecting?'':'disabled')+'>停止虚拟定位</button></div>');
  $('#locationBox').innerHTML=lb.join('');

  const profiles=d.profiles||[];
  const kaRules=d.keepAliveRules||[];
  const kaByPid=new Map(kaRules.filter(r=>r&&r.profileId).map(r=>[String(r.profileId),r]));
  const readers=d.readers||[];
  const otherChip=readers.find(r=>String(r.id||'').toLowerCase().startsWith('estk:')&&!r.selected);
  const chipBar=otherChip?'<div class="row" style="margin:0 0 12px"><button data-act="chipQuick" data-reader="'+esc(otherChip.id)+'" class="tonal">一键切至双芯片 '+esc(otherChip.name)+'</button></div>':'';
  $('#profilesBox').innerHTML=chipBar+(profiles.length?profiles.map((p,i)=>{
    const badge=isoBadge(p.alias,p.iccidPrefix);
    const pid=profileIdOf(p,i);
    const ka=kaByPid.get(pid);
    const kaText=ka&&ka.intervalDays?(' · 保号 '+esc(ka.intervalDays)+'d'):'';
    return '<div class="profile'+(p.enabled?' active':'')+'">'+badge+'<div class="meta"><div>'+esc(p.alias||('Profile '+(i+1)))+'</div><small class="mono">'+(p.iccidSuffix?('尾号 '+esc(p.iccidSuffix)):'')+(p.enabled?' · 当前驻网激活':'')+kaText+'</small></div><div class="acts">'+
      (p.enabled?'<button disabled class="tonal">当前驻网</button>':'<button data-act="switch5" data-profile="'+esc(pid)+'" class="primary">5分钟接码</button><button data-act="switchPerm" data-profile="'+esc(pid)+'">持久切卡</button><button data-act="kaNow" data-profile="'+esc(pid)+'">立即保号</button>')+
      '</div></div>';
  }).join(''):'<div class="muted">当前读卡通道内暂无已安装的 eSIM Profile。</div>');

  const messages=d.messages||[];
  $('#smsBox').innerHTML=messages.length?messages.map(m=>{
    const rawSender=String(m.sender||'');
    const isCall=/^(?:\u{1F4DE}\s*)?来电\s*[:·：]/u.test(rawSender);
    const cleanSender=isCall?('呼入来电 · '+(rawSender.replace(/^(?:\u{1F4DE}\s*)?来电\s*[:·：]\s*/u,'').trim()||'未知号码')):rawSender;
    const otpCode=!isCall?(m.otp||extractOtpJs(m.body)):'';
    return '<div class="msg"><div class="top"><span class="mono" style="font-weight:700;color:var(--fg)">'+esc(cleanSender)+'</span><span>'+fmtEpoch(m.receivedAtMillis)+(m.delivered?' · 已投递':' · 待补发')+'</span></div><div class="body">'+esc(m.body)+'</div>'+(otpCode?renderKeycaps(otpCode,m.receivedAtMillis):'')+'</div>';
  }).join(''):'<div class="muted">暂无本机接收到的短信记录。</div>';

  const opts=profiles.map((p,i)=>'<option value="'+esc(profileIdOf(p,i))+'">'+esc((p.alias||('Profile '+(i+1)))+' (尾号 '+(p.iccidSuffix||'?')+')')+'</option>').join('');
  const readerOpts=readers.map(r=>'<option value="'+esc(r.id)+'"'+(r.selected?' selected':'')+'>'+esc((r.selected?'[当前] ':'')+r.name+' ('+r.id+')')+'</option>').join('');
  const activeReaderKey=readers.filter(r=>r.selected).map(r=>r.id).join(',');
  const readerChanged=S.activeReaderKey!=null&&S.activeReaderKey!==activeReaderKey;
  S.activeReaderKey=activeReaderKey;
  $('#advancedBox').innerHTML=
    '<label for="aProfile">目标 Profile</label><select id="aProfile">'+opts+'</select>'+
    '<label for="aAlias">修改卡片备注名</label><input id="aAlias" placeholder="例如 英国主力 +44">'+
    '<div class="row"><button data-act="rename">保存备注名</button><button data-act="kaSet">设 90 天保号</button><button data-act="kaOff">关闭保号</button></div>'+
    '<div class="subpod"><div style="font-size:.73rem;font-weight:800;color:var(--err);letter-spacing:.06em">二步防误删保险舱</div>'+
    '<label for="aToken">一次性删除确认令牌（绑定当前目标卡）</label><input id="aToken" class="mono" placeholder="点击“申请删除令牌”生成">'+
    '<div id="aDeleteHint" class="muted" style="margin-top:6px;color:var(--warn)"></div>'+
    '<div class="row"><button data-act="deleteReq" class="danger">1. 申请删除令牌</button><button data-act="deleteConfirm" class="danger">2. 确认抹除卡片</button><button data-act="deleteCancel">取消删除令牌</button></div></div>'+
    '<div class="subpod"><div style="font-size:.73rem;font-weight:800;color:var(--accent);letter-spacing:.06em">远程写入新 eSIM</div>'+
    '<div class="form-split r72-28"><div><label for="aAc">激活码 LPA:1$…</label><input id="aAc" class="mono" placeholder="LPA:1$smdp$matching-id"></div><div><label for="aCc">确认码（可选）</label><input id="aCc" class="mono" placeholder="可选"></div></div>'+
    '<div class="row"><button data-act="download" class="primary">下载并写入芯片</button></div></div>'+
    (readers.length?'<label for="aReader">物理卡槽 / 双芯片通道</label><select id="aReader">'+readerOpts+'</select><div class="row"><button data-act="reader">切换读卡器 / 芯片</button></div>':'');

  const aProfileEl=$('#aProfile');
  const prevProfileId=snap.aProfile||S.selectedProfileId||'';
  const hasPrevProfile=Boolean(prevProfileId)&&aProfileEl&&[...aProfileEl.options].some(o=>o.value===prevProfileId);
  if(!readerChanged&&hasPrevProfile){
    aProfileEl.value=prevProfileId;
  }
  const nextProfileId=aProfileEl?aProfileEl.value:'';
  const profileTargetChanged=readerChanged||(Boolean(prevProfileId)&&prevProfileId!==nextProfileId);
  S.selectedProfileId=nextProfileId;
  if(profileTargetChanged){
    S.deleteReqSeq++;
  }
  if(profileTargetChanged||!S.pendingDeleteProfileId||S.pendingDeleteProfileId!==nextProfileId){
    S.pendingDeleteToken='';
    S.pendingDeleteProfileId='';
    S.pendingDeleteTargetLabel='';
  }

  Object.keys(snap).forEach(id=>{
    if(id==='aProfile')return;
    if(id==='aReader'&&readerChanged)return;
    if((id==='aAlias'||id==='aToken')&&profileTargetChanged)return;
    if(snap[id]==null||snap[id]==='')return;
    const el=$('#'+id);if(!el)return;
    if(el.tagName==='SELECT'){if([...el.options].some(o=>o.value===snap[id]))el.value=snap[id]}
    else el.value=snap[id];
  });
  if(S.pendingDeleteToken&&S.pendingDeleteProfileId===nextProfileId){const tk=$('#aToken');if(tk)tk.value=S.pendingDeleteToken}
  syncPendingDeleteHint();
  if(focusId&&!(profileTargetChanged&&(focusId==='aAlias'||focusId==='aToken'))){const fe=$('#'+focusId);if(fe)try{fe.focus()}catch(_){}}
}

async function refresh(quiet){
  if(S.busy)return;S.busy=true;
  try{
    S.data=await api('/api/v1/dashboard');
    $('#login').classList.add('hide');$('#app').classList.remove('hide');
    render();
  }catch(e){
    if(!quiet)showNotice('刷新失败：'+e.message,true);
    if(/401|unauthorized|invalid_token/i.test((e&&e.code)||e.message)){if(S.timer){clearInterval(S.timer);S.timer=null}$('#login').classList.remove('hide');$('#app').classList.add('hide');showNotice('访问令牌无效或已过期，请重新输入网关 Bearer Token。',true)}
  }finally{S.busy=false}
}

document.addEventListener('change',ev=>{
  if(ev.target&&ev.target.id==='aProfile'){
    const nextId=ev.target.value||'';
    if(S.selectedProfileId&&S.selectedProfileId!==nextId){
      S.deleteReqSeq++;
      const al=$('#aAlias');if(al)al.value='';
      clearPendingDeleteUi();
    }
    S.selectedProfileId=nextId;
  }
});

document.addEventListener('click',async ev=>{
  const btn=ev.target.closest('[data-act]');if(!btn)return;
  const act=btn.dataset.act;
  const targetProfile=btn.dataset.profile||btn.dataset.idx;
  const run=async(fn,okMsg)=>{btn.disabled=true;try{const r=await fn();showNotice(okMsg||'完成',false);await refresh(true);return r}catch(e){showNotice(e.message,true)}finally{btn.disabled=false}};
  if(act==='back')return run(()=>api('/api/v1/back','POST',{}),'已切回默认主卡');
  if(act==='default')return run(()=>api('/api/v1/default','POST',{}),'已设为默认主卡');
  if(act==='kick')return run(()=>api('/api/v1/network/kick','POST',{}),'已向基带下发快速重搜指令');
  if(act==='retry')return run(()=>api('/api/v1/sms/retry','POST',{}),'已触发补发');
  if(act==='deleteCancel')return run(async()=>{clearPendingDeleteUi();return api('/api/v1/delete/cancel','POST',{})},'已取消待删除令牌');
  if(act==='switch5')return run(()=>api('/api/v1/switch','POST',{profile:String(targetProfile),temporaryMinutes:5}),'已开始切卡（5分钟后回滚）');
  if(act==='switchPerm')return run(()=>api('/api/v1/switch','POST',{profile:String(targetProfile)}),'已开始常驻切卡');
  if(act==='kaNow')return run(()=>api('/api/v1/keepalive','POST',{profile:String(targetProfile),runNow:true}),'保号任务已启动');
  if(act==='kaSet')return run(()=>api('/api/v1/keepalive','POST',{profile:$('#aProfile').value,intervalDays:90}),'已设定 90 天保号');
  if(act==='kaOff')return run(()=>api('/api/v1/keepalive','POST',{profile:$('#aProfile').value,intervalDays:0}),'已关闭定时保号');
  if(act==='rename')return run(async()=>{const r=await api('/api/v1/rename','POST',{profile:$('#aProfile').value,alias:$('#aAlias').value});const al=$('#aAlias');if(al)al.value='';return r},'已重命名');
  if(act==='deleteReq')return (async()=>{
    const sel=$('#aProfile');
    const pid=sel?sel.value:'';
    if(!pid){showNotice('请先选择目标 Profile',true);return}
    const reqSeq=++S.deleteReqSeq;
    const reqReaderKey=S.activeReaderKey;
    btn.disabled=true;
    try{
      const r=await api('/api/v1/delete/request','POST',{profile:pid});
      const boundId=(r&&(r.profileId||r.id||r.iccid))?String(r.profileId||r.id||r.iccid):String(pid);
      const curSel=$('#aProfile');
      const curPid=curSel?curSel.value:'';
      if(reqSeq!==S.deleteReqSeq||reqReaderKey!==S.activeReaderKey||curPid!==boundId){
        showNotice('目标 Profile 已切换，已丢弃原卡的删除令牌',true);
        return;
      }
      const suffix=(r&&r.iccidSuffix)?String(r.iccidSuffix):(boundId.length>=4?boundId.slice(-4):boundId);
      const boundLabel=(r.target||'目标卡')+(suffix?(' (尾号 '+suffix+')'):'');
      S.pendingDeleteToken=r.token||'';
      S.pendingDeleteProfileId=boundId;
      S.pendingDeleteTargetLabel=boundLabel;
      const tk=$('#aToken');if(tk)tk.value=S.pendingDeleteToken;
      syncPendingDeleteHint();
      showNotice('删除令牌已生成（绑定：'+boundLabel+'）',false);
      await refresh(true);
    }catch(e){showNotice(e.message,true)}finally{btn.disabled=false}
  })();
  if(act==='deleteConfirm')return (async()=>{
    const sel=$('#aProfile');
    const curPid=sel?sel.value:'';
    const tk=$('#aToken');
    const tok=(tk?tk.value:'').trim();
    if(!curPid){showNotice('请先选择目标 Profile',true);return}
    if(!tok){showNotice('请先填写删除确认令牌',true);return}
    if(S.pendingDeleteToken&&tok===S.pendingDeleteToken&&S.pendingDeleteProfileId!==curPid){
      clearPendingDeleteUi();
      showNotice('删除令牌与当前选中 Profile 不匹配，已取消，请重新申请',true);
      return;
    }
    btn.disabled=true;
    try{
      const r=await api('/api/v1/delete/confirm','POST',{token:tok,profile:curPid});
      clearPendingDeleteUi();
      showNotice('已删除：'+(r.target||curPid),false);
      await refresh(true);
    }catch(e){
      if((e&&e.code)==='delete_target_mismatch'||e.message==='delete_target_mismatch'){
        clearPendingDeleteUi();
        showNotice(ERR_MAP.delete_target_mismatch,true);
      }else{
        showNotice(e.message,true);
      }
    }finally{btn.disabled=false}
  })();
  if(act==='download')return run(()=>api('/api/v1/download','POST',{activationCode:$('#aAc').value,confirmationCode:$('#aCc').value||undefined}),'下载已完成');
  if(act==='reader')return run(()=>{const sel=$('#aReader');return api('/api/v1/reader','POST',{reader:sel?sel.value:'1'})},'已切换读卡器/芯片');
  if(act==='chipQuick')return run(()=>api('/api/v1/reader','POST',{reader:btn.dataset.reader}),'已切换芯片');
  if(act==='guardToggle')return run(()=>api('/api/v1/dataguard','POST',{enabled:!(S.data&&S.data.status&&S.data.status.dataGuard&&S.data.status.dataGuard.enabled)}),'流量卫士已更新');
  if(act==='guardApply')return run(()=>api('/api/v1/dataguard/apply','POST',{}),'已锁定当前卡数据');
  if(act==='proxyToggle')return run(()=>api('/api/v1/proxy/config','POST',{enabled:!(S.data&&S.data.status&&S.data.status.proxy&&S.data.status.proxy.enabled)}),'代理联动开关已更新');
  if(act==='proxyTest')return (async()=>{
    btn.disabled=true;
    try{
      const r=await api('/api/v1/proxy/test','POST',{controllerUrl:$('#pUrl').value,secret:$('#pSecret').value||undefined});
      showNotice(r.alive?('连接成功 · '+(r.version||'ok')):('连接失败 · '+(r.error||'')),!r.alive);
    }catch(e){showNotice(e.message,true)}finally{btn.disabled=false}
  })();
  if(act==='proxySave')return run(async()=>{
    const secEl=$('#pSecret');
    const body={enabled:true,controllerUrl:$('#pUrl').value,targetGroup:$('#pGroup').value};
    if(secEl&&secEl.value)body.secret=secEl.value;
    await api('/api/v1/proxy/config','POST',body);
    if(secEl)secEl.value='';
    S.proxyCfg={enabled:true,controllerUrl:body.controllerUrl,targetGroup:body.targetGroup};
    return S.proxyCfg;
  },'代理联动已保存并启用');
  if(act==='locApply')return (async()=>{
    const lat=parseFloat($('#locLat').value),lng=parseFloat($('#locLng').value);
    if(!isFinite(lat)||!isFinite(lng)){showNotice('请填写有效的经纬度',true);return}
    btn.disabled=true;
    try{
      const r=await api('/api/v1/location','POST',{latitude:lat,longitude:lng,label:$('#locName').value||undefined});
      showNotice(r.success?'已注入虚拟定位':'注入失败：请检查模拟位置权限',!r.success);
      await refresh(true);
    }catch(e){showNotice(e.message,true)}finally{btn.disabled=false}
  })();
  if(act==='locStop')return run(()=>api('/api/v1/location','DELETE',{}),'已停止虚拟定位');
  if(act==='copyOtp'){
    const otp=btn.dataset.otp||'';
    try{await navigator.clipboard.writeText(otp);showNotice('验证码 '+otp+' 已复制',false)}catch(_){showNotice('验证码：'+otp,false)}
    return;
  }
});

$('#loginBtn').onclick=async()=>{
  S.token=$('#token').value.trim();sessionStorage.setItem('roampilot_token',S.token);
  await refresh();
  if(!$('#app').classList.contains('hide')){startTimer();showNotice('已连接网关控制台',false)}
};
$('#token').addEventListener('keydown',e=>{if(e.key==='Enter')$('#loginBtn').click()});
$('#refresh').onclick=()=>refresh();

function startTimer(){
  if(S.timer)clearInterval(S.timer);
  S.timer=setInterval(()=>{if(!document.hidden)refresh(true)},8000);
}
(async()=>{
  if(!S.token){$('#login').classList.remove('hide');return}
  await refresh();
  if(!$('#app').classList.contains('hide'))startTimer();
})();
</script>
</body></html>''';
