<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>@LAB_NAME@</title>
<style>
  :root { --ink:#0f1b2d; --muted:#5b6b82; --line:#d9e1ec; --accent:#0b6bcb; --ok:#127a4b; --bg:#eef2f8; }
  * { box-sizing: border-box; }
  body { margin:0; font:16px/1.5 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; color:var(--ink); background:var(--bg); }
  main { max-width: 780px; margin: 0 auto; padding: 32px 18px 48px; }
  .card { background:#fff; border:1px solid var(--line); border-radius:14px; padding:28px; box-shadow:0 6px 24px rgba(15,27,45,.06); }
  h1 { margin:0 0 4px; font-size:1.55rem; letter-spacing:-.01em; }
  .sub { margin:0 0 18px; color:var(--muted); }
  .who { display:flex; gap:12px; align-items:center; padding:14px 0; border-top:1px solid var(--line); border-bottom:1px solid var(--line); }
  .avatar { width:44px; height:44px; border-radius:50%; background:var(--accent); color:#fff; display:grid; place-items:center; font-weight:700; }
  a { color:var(--accent); text-decoration:none; } a:hover { text-decoration:underline; }
  h2 { font-size:1rem; margin:24px 0 8px; text-transform:uppercase; letter-spacing:.06em; color:var(--muted); }
  table { width:100%; border-collapse:collapse; font-size:.92rem; }
  th, td { text-align:left; padding:7px 8px; border-bottom:1px solid var(--line); vertical-align:top; }
  th { color:var(--muted); font-weight:600; }
  code { font:0.88em ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; background:#f3f6fb; padding:1px 5px; border-radius:4px; }
  .pill { display:inline-block; padding:2px 10px; border-radius:99px; background:#e6f4ee; color:var(--ok); font-size:.8rem; font-weight:600; }
  .tags span { display:inline-block; margin:2px 6px 2px 0; padding:2px 10px; border-radius:99px; border:1px solid var(--line); font-size:.82rem; color:var(--muted); }
  footer { margin-top:18px; color:var(--muted); font-size:.85rem; }
</style>
</head>
<body>
<main>
<div class="card">
  <h1>@LAB_NAME@</h1>
  <p class="sub">A reproducible Kathara laboratory for network administration and security.</p>

  <div class="who">
    <div class="avatar">@OWNER_INITIAL@</div>
    <div><strong>@OWNER_NAME@</strong><br><a href="@OWNER_URL@">@OWNER_URL@</a></div>
  </div>

  <h2>Connection</h2>
  <table>
    <tr><th>Served by</th><td><code>webserver.@DOMAIN@</code> (<!--# echo var="server_addr" -->) over
      <span class="pill"><!--# echo var="scheme" --></span></td></tr>
    <tr><th>TLS</th><td><!--# echo var="ssl_protocol" default="none (plain HTTP)" --> &middot;
      <!--# echo var="ssl_cipher" default="-" --> &middot;
      key exchange group: <!--# echo var="ssl_curve" default="-" --></td></tr>
    <tr><th>TLS profile</th><td><code>@TLS_PROFILE@</code></td></tr>
    <tr><th>Your address</th><td><code><!--# echo var="remote_addr" --></code></td></tr>
  </table>

  <h2>Network plan</h2>
  <table>
    <tr><th>VLAN</th><th>Subnet</th><th>Purpose</th></tr>
    <tr><td>10</td><td><code>10.34.10.0/24</code></td><td>Servers: web server, DNS</td></tr>
    <tr><td>20</td><td><code>10.34.20.0/24</code></td><td>User endpoint</td></tr>
    <tr><td>30</td><td><code>10.34.30.0/24</code></td><td>Kali security-testing endpoint</td></tr>
    <tr><td>40</td><td><code>10.34.40.0/24</code></td><td>802.1X clients (DHCP .100&ndash;.200)</td></tr>
    <tr><td>&ndash;</td><td><code>10.34.50.0/24</code></td><td>RADIUS link: switch &harr; FreeRADIUS</td></tr>
  </table>

  <h2>Stack</h2>
  <p class="tags">
    <span>Kathara</span><span>Docker</span><span>OpenWrt</span><span>Open vSwitch</span><span>hostapd</span>
    <span>FreeRADIUS + SQL</span><span>EAP-MD5</span><span>EAP-TTLS/PAP</span><span>Suricata IPS</span>
    <span>EveBox</span><span>Technitium DNS</span><span>Nginx</span><span>OpenSSL 3.5</span>
  </p>

  <footer>Generated for the lab domain <code>@DOMAIN@</code>.</footer>
</div>
</main>
</body>
</html>
