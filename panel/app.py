# /opt/bluefalcon-server-suite/panel/app.py
from flask import Flask, render_template, request, redirect, url_for, session, send_file, Response, jsonify
import sqlite3, os, time, subprocess, re, psutil, threading

app = Flask(__name__)
app.secret_key = 'BlueFalcon_Enterprise_Secret_Key_2026'
APP_DIR = '/opt/bluefalcon-server-suite'
DB_PATH = f'{APP_DIR}/data/panel.db'
LOG_PATH = '/var/log/openvpn/status.log'

# ANSI escape â†’ HTML converter for terminal output
_ANSI_MAP = {
    '31': 'color:#F28B82', '91': 'color:#F28B82',
    '32': 'color:#34A853', '92': 'color:#81C995',
    '33': 'color:#FDD663', '93': 'color:#FDD663',
    '34': 'color:#A8C7FA', '94': 'color:#A8C7FA',
    '35': 'color:#D4A8F5', '36': 'color:#6FC3F7',
    '37': 'color:#E8EAED', '0':  '', '':   '',
}
def ansi_to_html(text):
    text = text.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')
    open_spans = [0]
    def repl(m):
        codes = m.group(1).split(';')
        # reset
        if codes[0] in ('0', '') and len(codes) == 1:
            closed = '</span>' * open_spans[0]
            open_spans[0] = 0
            return closed
        parts = []
        for c in codes:
            if c == '1': parts.append('font-weight:bold')
            elif c in _ANSI_MAP and _ANSI_MAP[c]: parts.append(_ANSI_MAP[c])
        if parts:
            open_spans[0] += 1
            return f'<span style="{";".join(parts)}">'
        return ''
    result = re.sub(r'\x1b\[([0-9;]*)m', repl, text)
    result = re.sub(r'\x1b(?:\[[^a-zA-Z]*[a-zA-Z]|.)', '', result)
    result += '</span>' * open_spans[0]
    return result

# ANSI color shortcuts for Python-written log messages
_BB  = '\x1b[1;34m'  # bold blue
_GRN = '\x1b[0;32m'  # green
_RED = '\x1b[0;31m'  # red
_YLW = '\x1b[0;33m'  # yellow
_CYN = '\x1b[0;36m'  # cyan
_NC  = '\x1b[0m'     # reset

def get_db():
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    return conn

def init_db():
    conn = get_db()
    conn.execute('CREATE TABLE IF NOT EXISTS admin (username TEXT, password TEXT)')
    conn.execute('CREATE TABLE IF NOT EXISTS settings (server_name TEXT, protocol TEXT, port INTEGER, dns TEXT, dns2 TEXT, conn_limit TEXT, panel_port INTEGER, is_installed INTEGER DEFAULT 0)')
    
    # v2.4 Migration: Safely add public_ip column if it doesn't exist
    try:
        conn.execute('ALTER TABLE settings ADD COLUMN public_ip TEXT')
    except sqlite3.OperationalError:
        pass

    # v3.9 Migration: Safely add display_name column for human-readable server name
    try:
        conn.execute("ALTER TABLE settings ADD COLUMN display_name TEXT DEFAULT 'BlueFalcon Node'")
    except sqlite3.OperationalError:
        pass

    conn.execute('CREATE TABLE IF NOT EXISTS users (display_name TEXT, system_name TEXT, password TEXT, exp_days INTEGER, status TEXT, rx INTEGER DEFAULT 0, tx INTEGER DEFAULT 0)')
    conn.execute('CREATE TABLE IF NOT EXISTS wg_users (display_name TEXT, system_name TEXT, pub_key TEXT, ip_address TEXT, exp_days INTEGER, status TEXT, rx INTEGER DEFAULT 0, tx INTEGER DEFAULT 0)')
    conn.execute('CREATE TABLE IF NOT EXISTS warp (is_installed INTEGER DEFAULT 0)')
    
    cursor = conn.cursor()
    cursor.execute("SELECT COUNT(*) FROM settings WHERE server_name='openvpn'")
    if cursor.fetchone()[0] == 0:
        conn.execute("INSERT INTO settings (server_name, protocol, port, dns, dns2, conn_limit, panel_port, is_installed) VALUES ('openvpn', 'udp', 1194, '8.8.8.8', '8.8.4.4', '1', 5000, 0)")
        
    cursor.execute("SELECT COUNT(*) FROM settings WHERE server_name='wireguard'")
    if cursor.fetchone()[0] == 0:
        conn.execute("INSERT INTO settings (server_name, protocol, port, dns, dns2, conn_limit, panel_port, is_installed) VALUES ('wireguard', 'udp', 51820, '8.8.8.8', '8.8.4.4', '1', 5000, 0)")
        
    cursor.execute("SELECT COUNT(*) FROM warp")
    if cursor.fetchone()[0] == 0:
        conn.execute("INSERT INTO warp (is_installed) VALUES (0)")
    conn.commit()
    conn.close()

init_db()

# --- Utility Functions ---
def get_traffic():
    live_traffic = {}; live_rx = 0; live_tx = 0
    if not os.path.exists(LOG_PATH):
        return live_traffic, live_rx, live_tx
    try:
        with open(LOG_PATH, "r") as f:
            for line in f.readlines():
                parts = line.strip().split(",")
                if parts[0] == "CLIENT_LIST" and len(parts) >= 7:
                    user = parts[1]
                    try:
                        rx = int(parts[5]); tx = int(parts[6])
                        live_traffic[user] = {"rx": rx, "tx": tx}
                        live_rx += rx; live_tx += tx
                    except ValueError: pass
    except (FileNotFoundError, PermissionError): pass
    return live_traffic, live_rx, live_tx

def get_wg_traffic():
    traffic = {}
    try:
        output = subprocess.getoutput('wg show wg0 transfer')
        conn = get_db()
        users = {row['pub_key']: row['system_name'] for row in conn.execute('SELECT pub_key, system_name FROM wg_users').fetchall()}
        conn.close()
        for line in output.split('\n'):
            parts = line.strip().split('\t')
            if len(parts) == 3:
                pub_key, rx, tx = parts
                if pub_key in users:
                    traffic[users[pub_key]] = {"rx": int(rx), "tx": int(tx)}
    except Exception: pass
    return traffic

def format_bytes(b):
    if not isinstance(b, (int, float)): return "0.0 KB"
    if b < 1048576: return f"{b/1024:.1f} KB"
    elif b < 1073741824: return f"{b/1048576:.1f} MB"
    else: return f"{b/1073741824:.2f} GB"

app.jinja_env.filters['format_bytes'] = format_bytes

@app.route('/api/sysinfo')
def sysinfo():
    if 'admin_logged_in' not in session: return {"error": "unauthorized"}, 401
    
    net_io = psutil.net_io_counters(pernic=True)
    stats_data = {'global': {'rx': 0, 'tx': 0}, 'ovpn': {'rx': 0, 'tx': 0}, 'wg': {'rx': 0, 'tx': 0}, 'warp': {'rx': 0, 'tx': 0}}
    
    for nic, io in net_io.items():
        if not nic.startswith(('lo', 'tun', 'wg', 'veth', 'docker', 'br-')):
            stats_data['global']['rx'] += io.bytes_recv
            stats_data['global']['tx'] += io.bytes_sent
        elif nic.startswith('wgcf'):
            stats_data['warp']['rx'] += io.bytes_recv
            stats_data['warp']['tx'] += io.bytes_sent
        elif nic.startswith('tun'):
            stats_data['ovpn']['rx'] += io.bytes_recv
            stats_data['ovpn']['tx'] += io.bytes_sent
        elif nic.startswith('wg'):
            stats_data['wg']['rx'] += io.bytes_recv
            stats_data['wg']['tx'] += io.bytes_sent

    return {
        "cpu": psutil.cpu_percent(interval=None),
        "cpu_cores": psutil.cpu_percent(interval=None, percpu=True),
        "ram_percent": psutil.virtual_memory().percent,
        "ram_used": format_bytes(psutil.virtual_memory().used),
        "ram_total": format_bytes(psutil.virtual_memory().total),
        "swap_percent": psutil.swap_memory().percent,
        "swap_used": format_bytes(psutil.swap_memory().used),
        "swap_total": format_bytes(psutil.swap_memory().total),
        "disk_percent": psutil.disk_usage('/').percent,
        "disk_used": format_bytes(psutil.disk_usage('/').used),
        "disk_total": format_bytes(psutil.disk_usage('/').total),
        "net": stats_data,
        "uptime": int(time.time() - psutil.boot_time()),
        "threads": sum(p.info['num_threads'] for p in psutil.process_iter(['num_threads']) if p.info['num_threads']),
        "conn_tcp": len([c for c in psutil.net_connections(kind='tcp') if c.status == 'ESTABLISHED']),
        "conn_udp": len(psutil.net_connections(kind='udp'))
    }

@app.route('/api/user_traffic')
def user_traffic():
    if 'admin_logged_in' not in session: return {"error": "unauthorized"}, 401
    ovpn_traffic, _, _ = get_traffic()
    wg_traffic = get_wg_traffic()
    return {"ovpn": ovpn_traffic, "wg": wg_traffic}

# --- Core Routing ---
@app.route('/')
def index():
    admin = get_db().execute('SELECT * FROM admin').fetchone()
    settings = get_db().execute('SELECT * FROM settings').fetchone()
    if not admin or not settings: return redirect(url_for('wizard'))
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    return redirect(url_for('dashboard'))

# --- Master Setup Wizard ---
@app.route('/wizard', methods=['GET', 'POST'])
def wizard():
    if request.method == 'POST':
        conn = get_db()
        server_name = request.form.get('server_name', 'BlueFalcon Server')
        admin_user = request.form.get('admin_user', 'admin')
        admin_pass = request.form.get('admin_pass', 'admin')
        panel_port = int(request.form.get('panel_port', 2020))
        public_ip = request.form.get('public_ip', '127.0.0.1')
        
        selected_protocol = request.form.get('protocol', 'udp')
        selected_port = int(request.form.get('port', 1194))
        preset = request.form.get('dns_preset', '1.1.1.1')
        dns1 = request.form.get('custom_dns1', '8.8.8.8') if preset == 'custom' else preset
        dns2 = request.form.get('custom_dns2', '') if preset == 'custom' else '1.0.0.1' if dns1=='1.1.1.1' else '8.8.4.4' if dns1=='8.8.8.8' else '149.112.112.112' if dns1=='9.9.9.9' else '94.140.15.15' if dns1=='94.140.14.14' else ''
        conn_limit = request.form.get('conn_limit', 'unlimited')

        install_warp = request.form.get('install_warp') == 'on'
        install_openvpn = request.form.get('install_openvpn') == 'on'
        install_wireguard = request.form.get('install_wireguard') == 'on'
        wg_port = int(request.form.get('wg_port', 51820))
        warp_target = request.form.get('warp_target', '3')
        warp_license = request.form.get('warp_license', 'free')

        if install_openvpn:
            os.system(f"ufw allow {selected_port}/{selected_protocol} >/dev/null 2>&1")
            os.system(f"iptables -I INPUT -p {selected_protocol} --dport {selected_port} -j ACCEPT")
            os.system("netfilter-persistent save > /dev/null 2>&1")

        conn.execute('DELETE FROM admin')
        conn.execute('INSERT INTO admin (username, password) VALUES (?, ?)', (admin_user, admin_pass))
        
        conn.execute('DELETE FROM settings')
        
        ovpn_status = -1 if install_openvpn else 0
        wg_status = -1 if install_wireguard else 0
        warp_status = -1 if install_warp else 0 
        
        conn.execute('INSERT INTO settings (server_name, display_name, protocol, port, dns, dns2, conn_limit, panel_port, is_installed, public_ip) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', 
                    ('openvpn', server_name, selected_protocol, selected_port, dns1, dns2, conn_limit, panel_port, ovpn_status, public_ip))
        conn.execute('INSERT INTO settings (server_name, display_name, protocol, port, dns, dns2, conn_limit, panel_port, is_installed, public_ip) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', 
                    ('wireguard', server_name, 'udp', wg_port, dns1, dns2, conn_limit, panel_port, wg_status, public_ip))
        
        conn.execute('DELETE FROM warp')
        conn.execute('INSERT INTO warp (is_installed) VALUES (?)', (warp_status,))
        conn.commit(); conn.close()
        
        if install_warp:
            with open('/tmp/warp_intent.txt', 'w') as f: f.write(f"{warp_target}\n{warp_license}")

        return redirect(url_for('stream_ui'))
    
    server_ip = os.popen("curl -s4 ifconfig.me --connect-timeout 2").read().strip()
    return render_template('wizard.html', server_ip=server_ip)

@app.route('/stream_ui')
def stream_ui():
    return render_template('stream.html')

@app.route('/api/install_execute')
def install_execute():
    def generate():
        conn = get_db()
        warp_pending = conn.execute('SELECT is_installed FROM warp').fetchone()[0] == -1
        ovpn_pending = conn.execute("SELECT is_installed FROM settings WHERE server_name='openvpn'").fetchone()[0] == -1
        wg_pending = conn.execute("SELECT is_installed FROM settings WHERE server_name='wireguard'").fetchone()[0] == -1
        conn.close()

        yield "data: [INFO] INITIALIZING BLUEFALCON DEPLOYMENT SEQUENCE\n\n"
        time.sleep(1)

        if ovpn_pending:
            yield "data: \n\n"
            yield "data: [OPENVPN] Starting Core Configuration...\n\n"
            process = subprocess.Popen(['bash', f'{APP_DIR}/core/openvpn/core_setup.sh'], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            for line in iter(process.stdout.readline, ''): yield f"data: {line}\n\n"
            process.stdout.close(); process.wait()
            
            conn = get_db()
            conn.execute("UPDATE settings SET is_installed=1 WHERE server_name='openvpn'")
            conn.commit(); conn.close()
            
        if wg_pending:
            yield "data: \n\n"
            yield "data: [WIREGUARD] Starting Core Configuration...\n\n"
            conn = get_db()
            wg_port = conn.execute("SELECT port FROM settings WHERE server_name='wireguard'").fetchone()[0]
            conn.close()
            
            process = subprocess.Popen(['bash', f'{APP_DIR}/core/wireguard/core_setup.sh', str(wg_port)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            for line in iter(process.stdout.readline, ''): yield f"data: {line}\n\n"
            process.stdout.close(); process.wait()
            
            conn = get_db()
            conn.execute("UPDATE settings SET is_installed=1 WHERE server_name='wireguard'")
            conn.commit(); conn.close()
        
        if warp_pending:
            yield "data: \n\n"
            yield "data: [WARP] Starting Cloudflare Engine Deployment...\n\n"
            try:
                with open('/tmp/warp_intent.txt', 'r') as f: target, license_key = f.read().splitlines()
            except:
                target, license_key = "3", "free"
                
            process2 = subprocess.Popen(['bash', f'{APP_DIR}/core/warp/action.sh', 'install', target, license_key], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            for line in iter(process2.stdout.readline, ''): yield f"data: {line}\n\n"
            process2.stdout.close(); process2.wait()
            
            conn = get_db()
            conn.execute('UPDATE warp SET is_installed=1')
            conn.commit(); conn.close()
            
        yield "data: \n\n"
        yield "data: [SUCCESS] DEPLOYMENT COMPLETE. REDIRECTING...\n\n"
        
        conn = get_db()
        panel_port_row = conn.execute("SELECT panel_port FROM settings LIMIT 1").fetchone()
        panel_port = panel_port_row[0] if panel_port_row else 2020
        conn.close()

        if panel_port != 2020:
            os.system(f"sed -i -E 's/-b 0\\.0\\.0\\.0:[0-9]+ /-b 0.0.0.0:{panel_port} /g' /etc/systemd/system/bluefalcon-panel.service")
            os.system(f"ufw allow {panel_port}/tcp >/dev/null 2>&1")
            os.system(f"iptables -I INPUT -p tcp --dport {panel_port} -j ACCEPT")
            os.system("netfilter-persistent save > /dev/null 2>&1")

        yield f"data: [DONE:{panel_port}]\n\n"
        os.system("nohup bash -c 'sleep 2 && systemctl daemon-reload && systemctl restart bluefalcon-panel' >/dev/null 2>&1 &")
        
    return Response(generate(), mimetype='text/event-stream')

# --- Login & Dashboards ---
@app.route('/login', methods=['GET', 'POST'])
def login():
    error = None
    if request.method == 'POST':
        conn = get_db()
        admin = conn.execute('SELECT * FROM admin WHERE username = ? AND password = ?', (request.form['username'], request.form['password'])).fetchone()
        conn.close()
        if admin:
            session['admin_logged_in'] = True
            return redirect(url_for('dashboard'))
        error = "Invalid Credentials"
            
    return render_template('login.html', error=error)

@app.route('/logout')
def logout():
    session.clear()
    return redirect(url_for('login'))

@app.route('/dashboard')
def dashboard():
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    conn = get_db()
    settings = conn.execute('SELECT * FROM settings').fetchone()
    ovpn_row = conn.execute("SELECT is_installed FROM settings WHERE server_name='openvpn'").fetchone()
    wg_row = conn.execute("SELECT is_installed FROM settings WHERE server_name='wireguard'").fetchone()
    warp_row = conn.execute('SELECT is_installed FROM warp').fetchone()
    conn.close()
    
    ovpn_installed = ovpn_row[0] == 1 if ovpn_row else False
    wg_installed = wg_row[0] == 1 if wg_row else False
    warp_installed = warp_row[0] == 1 if warp_row else False
    
    _, t_rx, t_tx = get_traffic()
    return render_template('dashboard.html', settings=settings, t_rx=t_rx, t_tx=t_tx, ovpn_installed=ovpn_installed, wg_installed=wg_installed, warp_installed=warp_installed)

# --- OpenVPN Management ---
@app.route('/openvpn', methods=['GET', 'POST'])
def openvpn_dashboard():
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    conn = get_db()
    
    if request.method == 'POST':
        disp_name = request.form.get('new_user')
        sys_name = re.sub(r'[^a-zA-Z0-9]', '_', disp_name).lower()
        p = request.form.get('new_pass')
        exp = int(request.form.get('exp_days', 0))
        ts = 0 if exp == 0 else int(time.time()) + (exp * 86400)
        
        if not conn.execute('SELECT 1 FROM users WHERE system_name = ?', (sys_name,)).fetchone():
            conn.execute('INSERT INTO users (display_name, system_name, password, exp_days, status, rx, tx) VALUES (?, ?, ?, ?, ?, 0, 0)', (disp_name, sys_name, p, ts, 'active'))
            conn.commit()
            with open("/etc/openvpn/server/auth/users.db", "w") as f:
                for u in conn.execute('SELECT system_name, password, exp_days, status FROM users').fetchall():
                    f.write(f"{u['system_name']}:{u['password']}:{u['exp_days']}:{u['status']}\n")
            subprocess.run(['bash', f'{APP_DIR}/core/openvpn/add_user.sh', sys_name, p], check=False)
        return redirect(url_for('openvpn_dashboard'))

    users = conn.execute('SELECT * FROM users').fetchall()
    settings = conn.execute("SELECT * FROM settings WHERE server_name='openvpn'").fetchone()
    conn.close()
    
    if settings is None:
        settings = {'is_installed': 0}
    
    live_traffic, _, _ = get_traffic()
    user_stats = {}
    
    for u in users:
        sys = u['system_name']
        saved_rx = int(u['rx']) if u['rx'] else 0
        saved_tx = int(u['tx']) if u['tx'] else 0
        active_rx = live_traffic.get(sys, {}).get('rx', 0)
        active_tx = live_traffic.get(sys, {}).get('tx', 0)
        user_stats[sys] = {"usage": saved_rx + saved_tx + active_rx + active_tx, "online": sys in live_traffic}

    return render_template('openvpn.html', users=users, settings=settings, stats=user_stats, current_time=int(time.time()))

def run_ovpn_task(protocol, port, dns1, dns2):
    log_file = '/var/log/bluefalcon_deploy.log'
    
    # Save the parameters for core_setup.sh which reads from args or environment
    # Actually, core_setup.sh takes parameters or reads defaults. 
    # The original core_setup.sh relies on settings db for port/protocol/dns.
    # We must update the DB first, then run core_setup.sh
    with open(log_file, 'a') as f:
        process = subprocess.Popen(
            ['bash', f'{APP_DIR}/core/openvpn/core_setup.sh'],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True
        )
        for line in iter(process.stdout.readline, ''):
            f.write(ansi_to_html(line))
            f.flush()
        process.wait()
        
        conn = sqlite3.connect(DB_PATH)
        conn.execute("UPDATE settings SET is_installed=1 WHERE server_name='openvpn'")
        conn.commit(); conn.close()
        
        f.write(f"\n[DONE]\n")

@app.route('/api/openvpn_stream', methods=['POST'])
def openvpn_stream():
    if 'admin_logged_in' not in session: return jsonify({"error": "Unauthorized"}), 401
    protocol = request.form.get('protocol', 'udp')
    port = int(request.form.get('port', 1194))
    preset = request.form.get('dns_preset', '1.1.1.1')
    dns1 = '8.8.8.8' if preset == '8.8.8.8' else '1.1.1.1'
    dns2 = '8.8.4.4' if preset == '8.8.8.8' else '1.0.0.1'
    
    conn = get_db()
    conn.execute("UPDATE settings SET protocol=?, port=?, dns=?, dns2=? WHERE server_name='openvpn'", 
                 (protocol, port, dns1, dns2))
    conn.commit(); conn.close()
    
    os.system(f"ufw allow {port}/{protocol} >/dev/null 2>&1")
    os.system(f"iptables -I INPUT -p {protocol} --dport {port} -j ACCEPT")
    os.system("netfilter-persistent save > /dev/null 2>&1")
    
    threading.Thread(target=run_ovpn_task, args=(protocol, port, dns1, dns2), daemon=True).start()
    return jsonify({"status": "started"})

# --- WIREGUARD ROUTES ---
def run_wg_task(action, port):
    log_file = '/var/log/bluefalcon_deploy.log'
    with open(log_file, 'a') as f:
        if action == 'install':
            process = subprocess.Popen(
                ['bash', f'{APP_DIR}/core/wireguard/core_setup.sh', str(port)],
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True
            )
            for line in iter(process.stdout.readline, ''):
                f.write(ansi_to_html(line))
                f.flush()
            process.wait()
            
            conn = sqlite3.connect(DB_PATH)
            conn.execute("UPDATE settings SET is_installed=1 WHERE server_name='wireguard'")
            conn.commit(); conn.close()
            
            f.write(f"\n[DONE]\n")

@app.route('/wireguard')
def wireguard():
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    
    conn = get_db()
    is_installed_row = conn.execute("SELECT is_installed FROM settings WHERE server_name='wireguard'").fetchone()
    is_installed = is_installed_row[0] == 1 if is_installed_row else False
    
    wg_port_row = conn.execute("SELECT port FROM settings WHERE server_name='wireguard'").fetchone()
    wg_port = wg_port_row[0] if wg_port_row else 51820
    
    users_data = []
    if is_installed:
        users = conn.execute('SELECT * FROM wg_users').fetchall()
        for u in users:
            users_data.append(dict(u))
    conn.close()
    
    return render_template('wireguard.html', is_installed=is_installed, wg_port=wg_port, users=users_data)

@app.route('/api/wireguard_stream')
def wireguard_stream():
    if 'admin_logged_in' not in session: return jsonify({"error": "Unauthorized"}), 401
    action = request.args.get('action')
    port = request.args.get('port', 51820)
    threading.Thread(target=run_wg_task, args=(action, port), daemon=True).start()
    return jsonify({"status": "started"})

@app.route('/api/add_wg_user', methods=['POST'])
def add_wg_user():
    if 'admin_logged_in' not in session: return jsonify({"error": "Unauthorized"}), 401
    name = request.form.get('name', '').strip()
    exp = request.form.get('exp', '30')
    if not name or not name.isalnum():
        return jsonify({"status": "error", "message": "Invalid client name. Use alphanumeric characters only."})
    
    conn = get_db()
    exists = conn.execute("SELECT 1 FROM wg_users WHERE system_name=?", (name,)).fetchone()
    conn.close()
    if exists:
        return jsonify({"status": "error", "message": "Client name already exists."})
        
    process = subprocess.run(['bash', f'{APP_DIR}/core/wireguard/add_user.sh', name, str(exp)], capture_output=True, text=True)
    if process.returncode == 0:
        return jsonify({"status": "success"})
    return jsonify({"status": "error", "message": process.stderr})

@app.route('/api/del_wg_user', methods=['POST'])
def del_wg_user():
    if 'admin_logged_in' not in session: return jsonify({"error": "Unauthorized"}), 401
    name = request.form.get('name')
    if name:
        subprocess.run(['bash', f'{APP_DIR}/core/wireguard/del_user.sh', name], check=False)
    return jsonify({"status": "success"})

@app.route('/api/download_wg_conf/<username>')
def download_wg_conf(username):
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    conf_path = f"/etc/wireguard/clients/{username}.conf"
    if os.path.exists(conf_path):
        u = get_db().execute('SELECT display_name FROM wg_users WHERE system_name = ?', (username,)).fetchone()
        s = get_db().execute("SELECT display_name FROM settings WHERE server_name='openvpn'").fetchone()
        srv_label = s['display_name'] if s and s['display_name'] else 'BlueFalcon'
        custom_name = f"{srv_label} - {u['display_name']}.conf" if u else f"{username}.conf"
        return send_file(conf_path, as_attachment=True, download_name=custom_name)
    return "Config file not found.", 404

@app.route('/api/toggle_user/<protocol>/<username>', methods=['POST'])
def toggle_user(protocol, username):
    if 'admin_logged_in' not in session: return jsonify({"error": "Unauthorized"}), 401
    
    if protocol == 'openvpn':
        u = get_db().execute('SELECT status FROM users WHERE system_name = ?', (username,)).fetchone()
        if not u: return jsonify({"error": "User not found"}), 404
        new_status = 'active' if u['status'] == 'paused' else 'paused'
        get_db().execute('UPDATE users SET status = ? WHERE system_name = ?', (new_status, username)).connection.commit()
        if new_status == 'paused':
            os.system(f"sed -i '/^{username}:/d' /etc/openvpn/server/auth/users.db")
            os.system(f"echo -e 'kill {username}\\nquit' | nc -w 1 127.0.0.1 7505 > /dev/null 2>&1 &")
        else:
            get_db().execute('UPDATE users SET rx = 0, tx = 0 WHERE system_name = ?', (username,)).connection.commit()
            psw = get_db().execute('SELECT password FROM users WHERE system_name = ?', (username,)).fetchone()['password']
            os.system(f"echo '{username}:{psw}' >> /etc/openvpn/server/auth/users.db")
        return jsonify({"status": "success", "new_status": new_status})
        
    elif protocol == 'wireguard':
        return jsonify({"status": "success"}) # Stub for wg pause/resume if implemented in future, since WG doesn't have pause logic right now in users.
    
    return jsonify({"error": "Invalid protocol"}), 400

@app.route('/api/get_wg_qr/<username>')
def get_wg_qr(username):
    if 'admin_logged_in' not in session: return "Unauthorized", 401
    conf_path = f"/etc/wireguard/clients/{username}.conf"
    if os.path.exists(conf_path):
        process = subprocess.run(['qrencode', '-t', 'SVG', '-r', conf_path], capture_output=True, text=True)
        if process.returncode == 0:
            return process.stdout, 200, {'Content-Type': 'image/svg+xml'}
    return "QR Code generation failed.", 404

# --- WARP Routing ---
def get_warp_trace():
    primary_if = os.popen("ip route show table main | awk '/default/ {print $5}' | head -1").read().strip()
    if not primary_if: primary_if = "eth0"
    vps_v4 = os.popen(f"ip -4 addr show {primary_if} 2>/dev/null | awk '/inet / {{print $2}}' | cut -d/ -f1 | head -1").read().strip() or "N/A"
    vps_v6 = os.popen("ip -6 -o addr show 2>/dev/null | grep -v ' wgcf' | awk '/inet6/ {print $4}' | cut -d/ -f1 | grep -v '^fe80' | grep -v '^::1' | head -1").read().strip() or "N/A"
    
    trace_v4 = os.popen("curl -s4 https://www.cloudflare.com/cdn-cgi/trace --connect-timeout 3 --max-time 5").read()
    trace_v6 = os.popen("curl -s6 https://www.cloudflare.com/cdn-cgi/trace --connect-timeout 3 --max-time 5").read()
    
    def parse(trace):
        status, ip = "off", "------------"
        for line in trace.split('\n'):
            if line.startswith('warp='): status = line.split('=')[1]
            if line.startswith('ip='): ip = line.split('=')[1]
        return status, ip

    w4_stat, w4_ip = parse(trace_v4)
    w6_stat, w6_ip = parse(trace_v6)
    return {"v4_vps": vps_v4, "v4_warp": w4_ip, "v4_status": w4_stat, "v6_vps": vps_v6, "v6_warp": w6_ip, "v6_status": w6_stat}

@app.route('/warp')
def warp_dashboard():
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    conn = get_db()
    settings = conn.execute("SELECT display_name FROM settings WHERE server_name='openvpn'").fetchone()
    if not settings:
        settings = conn.execute('SELECT display_name FROM settings').fetchone()
    conn.close()
    trace = get_warp_trace()
    wgcf_exists = os.path.exists('/etc/wireguard/wgcf.conf')
    return render_template('warp.html', trace=trace, is_installed=wgcf_exists, settings=settings)

@app.route('/warp/action/<action>', methods=['POST', 'GET'])
def warp_action(action):
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    script_path = f"{APP_DIR}/core/warp/action.sh"
    if action == "toggle": 
        os.system(f"bash {script_path} toggle")
    return redirect(url_for('warp_dashboard'))

def run_warp_script(action, script_path, target='3', license_key='free'):
    LOG_FILE = '/var/log/bluefalcon_deploy.log'
    with open(LOG_FILE, 'a') as f:
        if action == 'install':
            f.write("[INFO] INITIALIZING CLOUDFLARE WARP ENGINE...\n\n")
            process = subprocess.Popen(['bash', script_path, 'install', target, license_key], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            for line in iter(process.stdout.readline, ''):
                f.write(line)
                f.flush()
            process.wait()
            
            conn = sqlite3.connect(DB_PATH)
            conn.execute('UPDATE warp SET is_installed=1')
            conn.commit(); conn.close()
            
            f.write("\n\n[SUCCESS] WARP ENGINE DEPLOYED SUCCESSFULLY.\n\n")
        elif action == 'uninstall':
            f.write("[INFO] PURGING CLOUDFLARE WARP ENGINE...\n\n")
            process = subprocess.Popen(['bash', script_path, 'uninstall'], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            for line in iter(process.stdout.readline, ''):
                f.write(line)
                f.flush()
            process.wait()
            
            conn = sqlite3.connect(DB_PATH)
            conn.execute('UPDATE warp SET is_installed=0')
            conn.commit(); conn.close()
            
            f.write("\n\n[SUCCESS] WARP ENGINE PURGED.\n\n")
            
        f.write("[DONE]\n")

@app.route('/api/warp_stream')
def warp_stream():
    if 'admin_logged_in' not in session: return jsonify({"error": "Unauthorized"}), 401
    
    action = request.args.get('action')
    target = request.args.get('target', '3')
    license_key = request.args.get('license', 'free')
    script_path = f"{APP_DIR}/core/warp/action.sh"
    
    # Start background thread
    threading.Thread(target=run_warp_script, args=(action, script_path, target, license_key)).start()
    return jsonify({"status": "started"})

@app.route('/api/warp_log')
def warp_log():
    if 'admin_logged_in' not in session: return jsonify({"error": "Unauthorized"}), 401
    try:
        with open('/tmp/warp_install.log', 'r') as f:
            content = f.read()
        status = "running"
        if "[DONE]" in content:
            status = "done"
            content = content.replace("[DONE]\n", "")
        return jsonify({"log": ansi_to_html(content), "status": status})
    except:
        return jsonify({"log": "", "status": "not_running"})




# --- System Tools ---
def run_system_task(action, payload=None):
    log_file = '/var/log/bluefalcon_deploy.log'
    with open(log_file, 'a') as f:
        if action == 'update_system':
            f.write(f"{_BB}-----------------------------------------------------{_NC}\n")
            f.write(f"{_BB}                    Update System                    {_NC}\n")
            f.write(f"{_BB}-----------------------------------------------------{_NC}\n\n")
            f.write(f"{_BB}--- Updating Repositories ---{_NC}\n")
            f.flush()
            process = subprocess.Popen(
                'DEBIAN_FRONTEND=noninteractive apt-get update -y',
                shell=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True
            )
            for line in iter(process.stdout.readline, ''):
                f.write(line); f.flush()
            process.wait()
            
            f.write(f"\n{_BB}--- Upgrading Packages ---{_NC}\n")
            f.flush()
            process = subprocess.Popen(
                'DEBIAN_FRONTEND=noninteractive apt-get upgrade -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold"',
                shell=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True
            )
            for line in iter(process.stdout.readline, ''):
                f.write(line); f.flush()
            process.wait()
            f.write(f"\n[INFO] System update and upgrade successfully finished!\n\n")

        elif action == 'install_packages':
            pkgs = ['curl','wget','git','htop','unzip','zip','nano','net-tools',
                    'tmux','screen','socat','cron','ufw','iptables','nftables','qrencode','dnsutils']
            f.write(f"{_BB}-----------------------------------------------------{_NC}\n")
            f.write(f"{_BB}                   System Packages                   {_NC}\n")
            f.write(f"{_BB}-----------------------------------------------------{_NC}\n\n")
            f.flush()
            
            # 1. Install missing standard packages silently
            for pkg in pkgs:
                check = subprocess.run(f"dpkg-query -W -f='${{Status}}' {pkg} 2>/dev/null", shell=True, capture_output=True, text=True)
                if "ok installed" not in check.stdout:
                    subprocess.run(f"DEBIAN_FRONTEND=noninteractive apt-get install -yq {pkg} >/dev/null 2>&1", shell=True)
                f.write(f"[INFO] {pkg}\n")
                f.flush()
                
            # 2. Check and Install Docker
            docker_installed = False
            if subprocess.run("command -v docker", shell=True).returncode == 0:
                check_compose = subprocess.run("dpkg-query -W -f='${Status}' docker-compose-plugin 2>/dev/null", shell=True, capture_output=True, text=True)
                if "ok installed" in check_compose.stdout:
                    docker_installed = True
            
            if not docker_installed:
                docker_cmd = """
                export DEBIAN_FRONTEND=noninteractive
                apt-get update -y >/dev/null 2>&1
                apt-get install -y ca-certificates curl gnupg lsb-release >/dev/null 2>&1
                install -m 0755 -d /etc/apt/keyrings
                curl -fsSL "https://download.docker.com/linux/ubuntu/gpg" -o /etc/apt/keyrings/docker.asc
                chmod a+r /etc/apt/keyrings/docker.asc
                echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" | tee /etc/apt/sources.list.d/docker.list >/dev/null 2>&1
                apt-get update -y >/dev/null 2>&1
                apt-get install -yq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin >/dev/null 2>&1
                """
                subprocess.run(docker_cmd, shell=True)
                
            f.write(f"[INFO] Docker Engine & Compose\n")
            f.write("\nInstallation process finished,\n\n")
            f.flush()

        elif action == 'create_backup':
            f.write(f"[INFO] {_BB}CREATING SYSTEM BACKUP...{_NC}\n\n")
            f.write(f"{_BB}-----------------------------------------------------{_NC}\n\n")
            f.flush()
            timestamp = time.strftime("%Y%m%d_%H%M%S")
            backup_dir = "/var/backups/bluefalcon"
            os.makedirs(backup_dir, exist_ok=True)
            backup_file = f"{backup_dir}/bf_backup_{timestamp}.tar.gz"
            paths = []
            if os.path.exists("/etc/openvpn/server"): paths.append("/etc/openvpn/server")
            if os.path.exists(f"{APP_DIR}/data/panel.db"): paths.append(f"{APP_DIR}/data/panel.db")
            if os.path.exists("/etc/wireguard"): paths.append("/etc/wireguard")
            if not paths:
                f.write(f"[WARN] No configurations found to backup.\n\n")
            else:
                f.write(f"Paths: {_CYN}{', '.join(paths)}{_NC}\n\n")
                process = subprocess.Popen(
                    f"tar -czvf {backup_file} {' '.join(paths)}",
                    shell=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True
                )
                for line in iter(process.stdout.readline, ''):
                    f.write(line); f.flush()
                process.wait()
                if process.returncode == 0:
                    size = os.path.getsize(backup_file) / (1024 * 1024)
                    f.write(f"\n[SUCCESS] Backup created: {_CYN}{backup_file}{_NC} ({size:.2f} MB)\n\n")
                else:
                    f.write(f"\n[ERROR] Backup FAILED.\n\n")

        elif action == 'restore_backup':
            f.write(f"[INFO] {_BB}RESTORING BACKUP: {payload}...{_NC}\n\n")
            f.write(f"{_BB}-----------------------------------------------------{_NC}\n\n")
            f.flush()
            backup_file = f"/var/backups/bluefalcon/{payload}"
            if not os.path.exists(backup_file):
                f.write(f"[ERROR] Backup file not found.\n\n")
            else:
                process = subprocess.Popen(
                    f"tar -xzvf {backup_file} -C /",
                    shell=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True
                )
                for line in iter(process.stdout.readline, ''):
                    f.write(line); f.flush()
                process.wait()
                f.write(f"\n{_BB}Restarting services...{_NC}\n")
                os.system("systemctl restart openvpn-server@server 2>/dev/null")
                os.system("systemctl restart bluefalcon-panel 2>/dev/null")
                f.write(f"[ {_GRN}âœ”{_NC} ] Restore completed successfully.\n\n")

        f.write("[DONE]\n")

@app.route('/system')
def system_tools():
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    active_tab = request.args.get('tab', 'update')

    # SSH settings via sshd -T
    def get_ssh(key, default):
        try:
            out = os.popen(f"sshd -T 2>/dev/null | grep -i '^{key} '").read().strip()
            return out.split()[1] if out else default
        except: return default

    ssh_port   = get_ssh('port', '22')
    ssh_pw     = get_ssh('passwordauthentication', 'yes')
    ssh_pubkey = get_ssh('pubkeyauthentication', 'yes')

    # Package list with status
    std_pkgs = ['curl', 'wget', 'git', 'htop', 'unzip', 'zip', 'nano',
                'net-tools', 'tmux', 'screen', 'socat', 'cron',
                'ufw', 'iptables', 'nftables', 'qrencode', 'dnsutils']
    packages = []
    for pkg in std_pkgs:
        installed = os.system(f"dpkg-query -W -f='${{Status}}' {pkg} 2>/dev/null | grep -q 'ok installed'") == 0
        packages.append({'name': pkg, 'installed': installed})
    docker_ok = os.system("command -v docker >/dev/null 2>&1") == 0
    packages.append({'name': 'docker + compose', 'installed': docker_ok})

    return render_template('system.html',
        active_tab=active_tab,
        ssh_port=ssh_port, ssh_pw=ssh_pw, ssh_pubkey=ssh_pubkey,
        packages=packages)

@app.route('/api/system_action', methods=['POST'])
def system_action():
    if 'admin_logged_in' not in session: return jsonify({"error": "Unauthorized"}), 401
    action = request.args.get('action') or request.form.get('action')
    payload = request.form.get('filename')
    threading.Thread(target=run_system_task, args=(action, payload), daemon=True).start()
    return jsonify({"status": "started"})

@app.route('/api/system_log')
def system_log():
    if 'admin_logged_in' not in session: return jsonify({"error": "Unauthorized"}), 401
    try:
        if not os.path.exists('/var/log/bluefalcon_deploy.log'):
            return jsonify({"log": "", "status": "not_running"})
            
        with open('/var/log/bluefalcon_deploy.log', 'r') as f:
            content = f.read()
        
        status = "done" if content.strip().endswith("[DONE]") else "running"
        content = content.replace("[DONE]\n", "").replace("[DONE]", "")
        return jsonify({"log": ansi_to_html(content), "status": status})
    except:
        return jsonify({"log": "", "status": "not_running"})

@app.route('/api/change_ssh', methods=['POST'])
def change_ssh():
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    new_port = request.form.get('ssh_port', '').strip()
    if new_port.isdigit() and 1 <= int(new_port) <= 65535:
        os.system(f"grep -qE '^#?[[:space:]]*Port[[:space:]]+' /etc/ssh/sshd_config && sed -i -E 's/^#?[[:space:]]*Port[[:space:]]+.*/Port {new_port}/i' /etc/ssh/sshd_config || echo 'Port {new_port}' >> /etc/ssh/sshd_config")
        os.system(f"ufw allow {new_port}/tcp >/dev/null 2>&1")
        os.system(f"iptables -I INPUT -p tcp --dport {new_port} -j ACCEPT")
        os.system("netfilter-persistent save > /dev/null 2>&1")
        os.system("sshd -t && (systemctl restart sshd 2>/dev/null || service ssh restart 2>/dev/null)")
    return redirect(url_for('system_tools', tab='ssh'))

@app.route('/api/toggle_ssh', methods=['POST'])
def toggle_ssh():
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    key = request.form.get('key', '')
    current = request.form.get('current', 'yes').lower()
    new_val = 'no' if current == 'yes' else 'yes'
    allowed_keys = {'PasswordAuthentication', 'PubkeyAuthentication'}
    if key in allowed_keys:
        os.system(f"sed -i 's/^#*{key}.*/{key} {new_val}/' /etc/ssh/sshd_config")
        os.system("sshd -t && (systemctl restart sshd 2>/dev/null || service ssh restart 2>/dev/null)")
    return redirect(url_for('system_tools', tab='ssh'))

@app.route('/api/delete_backup', methods=['POST'])
def delete_backup():
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    filename = request.form.get('filename', '')
    if filename and filename.endswith('.tar.gz'):
        path = f"/var/backups/bluefalcon/{filename}"
        if os.path.exists(path): os.remove(path)
    return redirect(url_for('preferences', tab='backup'))

@app.route('/download_backup/<filename>')
def download_backup(filename):
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    path = f"/var/backups/bluefalcon/{filename}"
    if not os.path.exists(path): return "Backup not found", 404
    return send_file(path, as_attachment=True)

# --- Preferences (Settings, Logs, About) ---
@app.route('/preferences', methods=['GET', 'POST'])
def preferences():
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    conn = get_db()
    
    if request.method == 'POST':
        curr_settings = conn.execute("SELECT * FROM settings WHERE server_name='openvpn'").fetchone()
        if not curr_settings: curr_settings = conn.execute('SELECT * FROM settings').fetchone()
        old_panel_port = curr_settings['panel_port']
        old_vpn_port = curr_settings['port']
        old_vpn_proto = curr_settings['protocol']
        
        preset = request.form['dns_preset']
        raw_dns1 = request.form.get('custom_dns1', '8.8.8.8') if preset == 'custom' else preset
        raw_dns2 = request.form.get('custom_dns2', '') if preset == 'custom' else '1.0.0.1' if raw_dns1=='1.1.1.1' else '8.8.4.4' if raw_dns1=='8.8.8.8' else '149.112.112.112' if raw_dns1=='9.9.9.9' else '94.140.15.15' if raw_dns1=='94.140.14.14' else ''
        
        dns1 = raw_dns1.replace('\n', '').replace('\r', '').replace('"', '')
        dns2 = raw_dns2.replace('\n', '').replace('\r', '').replace('"', '')

        new_limit = request.form.get('conn_limit')
        new_panel_port = int(request.form.get('panel_port'))
        new_vpn_port = int(request.form.get('vpn_port'))
        new_vpn_proto = request.form.get('vpn_protocol')
        new_public_ip = request.form.get('public_ip', curr_settings['public_ip'])
        new_server_name = request.form.get('server_name', dict(curr_settings).get('display_name', curr_settings['server_name']))
        
        conn.execute("UPDATE settings SET dns=?, dns2=?, conn_limit=?, panel_port=?, port=?, protocol=?, public_ip=?, display_name=? WHERE server_name='openvpn'", (dns1, dns2, new_limit, new_panel_port, new_vpn_port, new_vpn_proto, new_public_ip, new_server_name))
        if request.form.get('admin_user') and request.form.get('admin_pass'):
            conn.execute('DELETE FROM admin')
            conn.execute('INSERT INTO admin (username, password) VALUES (?, ?)', (request.form['admin_user'], request.form['admin_pass']))
        conn.commit()

        needs_vpn_restart = False
        if dns1 != curr_settings['dns'] or dns2 != dict(curr_settings).get('dns2') or new_limit != curr_settings['conn_limit']:
            try:
                with open('/etc/openvpn/server/server.conf', 'r') as f: lines = f.readlines()
                with open('/etc/openvpn/server/server.conf', 'w') as f:
                    for line in lines:
                        if 'push "dhcp-option DNS' in line or 'duplicate-cn' in line: continue
                        f.write(line)
                    f.write(f'push "dhcp-option DNS {dns1}"\n')
                    if dns2: f.write(f'push "dhcp-option DNS {dns2}"\n')
                    if new_limit == "unlimited": f.write('duplicate-cn\n')
                needs_vpn_restart = True
            except: pass

        if new_vpn_port != old_vpn_port or new_vpn_proto != old_vpn_proto:
            os.system(f"sed -i 's/^port .*/port {new_vpn_port}/' /etc/openvpn/server/server.conf")
            os.system(f"sed -i 's/^proto .*/proto {new_vpn_proto}/' /etc/openvpn/server/server.conf")
            os.system(f"ufw delete allow {old_vpn_port}/{old_vpn_proto} >/dev/null 2>&1")
            os.system(f"ufw allow {new_vpn_port}/{new_vpn_proto} >/dev/null 2>&1")
            os.system(f"iptables -D INPUT -p {old_vpn_proto} --dport {old_vpn_port} -j ACCEPT")
            os.system(f"iptables -I INPUT -p {new_vpn_proto} --dport {new_vpn_port} -j ACCEPT")
            os.system("netfilter-persistent save > /dev/null 2>&1")
            needs_vpn_restart = True

        if needs_vpn_restart: os.system("systemctl restart openvpn-server@server")
        
        for u in conn.execute('SELECT system_name, password FROM users').fetchall(): 
            subprocess.run(['bash', f'{APP_DIR}/core/openvpn/add_user.sh', u['system_name'], u['password']], check=False)

        if new_panel_port != old_panel_port:
            os.system(f"ufw delete allow {old_panel_port}/tcp >/dev/null 2>&1")
            os.system(f"ufw allow {new_panel_port}/tcp >/dev/null 2>&1")
            os.system(f"iptables -D INPUT -p tcp --dport {old_panel_port} -j ACCEPT")
            os.system(f"iptables -I INPUT -p tcp --dport {new_panel_port} -j ACCEPT")
            os.system("netfilter-persistent save > /dev/null 2>&1")
            os.system(f"sed -i -E 's/-b 0\\.0\\.0\\.0:[0-9]+ /-b 0.0.0.0:{new_panel_port} /g' /etc/systemd/system/bluefalcon-panel.service")
            os.system("nohup bash -c 'sleep 1 && systemctl daemon-reload && systemctl restart bluefalcon-panel' >/dev/null 2>&1 &")
            
            host = request.host.split(':')[0]
            new_url = f"{request.scheme}://{host}:{new_panel_port}/preferences?tab=settings"
            return f"""<!DOCTYPE html>
<html lang="en">
<head>
    <title>Applying Changes...</title>
    <script src="https://cdn.tailwindcss.com"></script>
    <style>
        @import url('https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&display=swap');
        body {{ font-family: 'Inter', sans-serif; background-color: #0F0F11 !important; color: #F3F4F6 !important; }}
    </style>
</head>
<body class="min-h-screen flex items-center justify-center p-6">
    <div class="text-center bg-[#1C1C1E] border border-[#2C2C2E] p-10 rounded-2xl shadow-lg">
        <svg class="animate-spin h-10 w-10 text-[#34A853] mx-auto mb-4" fill="none" viewBox="0 0 24 24"><circle class="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" stroke-width="4"></circle><path class="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4zm2 5.291A7.962 7.962 0 014 12H0c0 3.042 1.135 5.824 3 7.938l3-2.647z"></path></svg>
        <h2 class="text-2xl font-bold text-white">Applying New Panel Port</h2>
        <p class="text-gray-400 mt-2 text-sm leading-relaxed">Please wait while the service securely restarts.<br>You will be redirected automatically.</p>
    </div>
    <script>
        setTimeout(function() {{
            window.location.href = "{new_url}";
        }}, 5000);
    </script>
</body>
</html>"""
            
        return redirect(url_for('preferences', tab='settings'))
        
    settings_row = conn.execute("SELECT * FROM settings WHERE server_name='openvpn'").fetchone()
    if not settings_row: settings_row = conn.execute('SELECT * FROM settings').fetchone()
    admin_row = conn.execute('SELECT * FROM admin').fetchone()
    conn.close()
    
    settings = dict(settings_row) if settings_row else {}
    admin = dict(admin_row) if admin_row else {}
    log_type = request.args.get('log_type', 'unified')
    active_tab = request.args.get('tab', 'settings')
    
    logs = ""
    if active_tab == 'logs':
        try:
            if log_type == 'unified': logs = os.popen("journalctl -u bluefalcon-panel -u openvpn-server@server -u wg-quick@wgcf -n 100 --no-pager").read()
            elif log_type == 'panel': logs = os.popen("journalctl -u bluefalcon-panel -n 100 --no-pager").read()
            elif log_type == 'openvpn': logs = os.popen("journalctl -u openvpn-server@server -n 100 --no-pager").read()
            elif log_type == 'warp': logs = os.popen("journalctl -u wg-quick@wgcf -n 100 --no-pager").read()
            elif log_type == 'auth': logs = os.popen("journalctl -u ssh.service -n 100 --no-pager 2>/dev/null").read()
            elif log_type == 'ufw': logs = os.popen("journalctl -k | grep UFW | tail -n 100").read()
            elif log_type == 'kernel': logs = os.popen("journalctl -k -n 100 --no-pager").read()
            elif log_type == 'pkg': logs = os.popen("tail -n 100 /var/log/dpkg.log 2>/dev/null").read()
            elif log_type == 'cron': logs = os.popen("journalctl -u cron -n 100 --no-pager").read()
        except Exception as e: logs = f"Error reading logs: {e}"

    # Load backups for backup tab
    backups = []
    if active_tab == 'backup':
        backup_dir = "/var/backups/bluefalcon"
        if os.path.exists(backup_dir):
            for fname in sorted(os.listdir(backup_dir), reverse=True):
                if fname.endswith('.tar.gz'):
                    path = os.path.join(backup_dir, fname)
                    size = os.path.getsize(path) / (1024 * 1024)
                    date = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(os.path.getmtime(path)))
                    backups.append({"filename": fname, "size": f"{size:.2f} MB", "date": date})

    app_version = "v2.5"
    try:
        with open(f"{APP_DIR}/CHANGELOG.md", "r") as f:
            first_line = f.readline()
            if "VERSION=" in first_line:
                app_version = "v" + first_line.split('"')[1]
    except: pass
    
    return render_template('preferences.html', settings=settings, admin=admin, logs=logs, current_type=log_type, active_tab=active_tab, app_version=app_version, backups=backups)

@app.route('/toggle/<sys_name>')
def toggle(sys_name):
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    conn = get_db()
    user = conn.execute('SELECT status FROM users WHERE system_name = ?', (sys_name,)).fetchone()
    new_status = 'paused' if user['status'] == 'active' else 'active'
    conn.execute('UPDATE users SET status = ? WHERE system_name = ?', (new_status, sys_name))
    conn.commit()
    with open("/etc/openvpn/server/auth/users.db", "w") as f:
        for u in conn.execute('SELECT system_name, password, exp_days, status FROM users').fetchall(): 
            f.write(f"{u['system_name']}:{u['password']}:{u['exp_days']}:{u['status']}\n")
    if new_status == 'paused': os.system(f"echo -e 'kill {sys_name}\\nquit' | nc -w 1 127.0.0.1 7505 > /dev/null 2>&1 &")
    return redirect(url_for('openvpn_dashboard'))

@app.route('/revoke/<sys_name>')
def revoke(sys_name):
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    get_db().execute('DELETE FROM users WHERE system_name = ?', (sys_name,)).connection.commit()
    os.system(f"sed -i '/^{sys_name}:/d' /etc/openvpn/server/auth/users.db")
    os.system(f"echo -e 'kill {sys_name}\\nquit' | nc -w 1 127.0.0.1 7505 > /dev/null 2>&1 &")
    os.system(f"cd {APP_DIR}/easy-rsa && ./easyrsa --batch revoke {sys_name} && ./easyrsa gen-crl")
    os.system(f"cp {APP_DIR}/easy-rsa/pki/crl.pem /etc/openvpn/server/ && chmod 644 /etc/openvpn/server/crl.pem")
    os.system(f"rm -f {APP_DIR}/configs/{sys_name}.ovpn")
    os.system(f"rm -f {APP_DIR}/configs/{sys_name}_manual.ovpn")
    return redirect(url_for('openvpn_dashboard'))

@app.route('/download/<sys_name>')
def download(sys_name):
    if 'admin_logged_in' not in session: return redirect(url_for('login'))
    u = get_db().execute('SELECT display_name FROM users WHERE system_name = ?', (sys_name,)).fetchone()
    s = get_db().execute("SELECT display_name FROM settings WHERE server_name='openvpn'").fetchone()
    file_path = f'{APP_DIR}/configs/{sys_name}.ovpn'
    if not os.path.exists(file_path): return "Error 404: Configuration file not found.", 404
    srv_label = s['display_name'] if s and s['display_name'] else 'BlueFalcon'
    custom_name = f"{srv_label} - {u['display_name']}.ovpn"
    return send_file(file_path, as_attachment=True, download_name=custom_name)

if __name__ == '__main__': app.run(host='0.0.0.0', port=2020)