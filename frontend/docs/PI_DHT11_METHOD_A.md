# Raspberry Pi DHT11 to Flutter (Method A)

This sends DHT11 readings directly from the Pi to the Windows Flutter app over a second WebSocket. The existing ROS/rosbridge connection remains unchanged. The Pi does not need ROS 2 for this method.

## Data flow

Pi GPIO DHT11 → Python server at ws://<PI-IP>:8765 → Flutter DHT service → Status tab card.

The server binds to LAN interfaces on TCP port 8765 and sends JSON every two seconds. Payload fields:

- schema: dht11.v1
- status: ok or sensor_error
- temperature_c: Celsius value (successful reads)
- humidity_pct: relative humidity (successful reads)
- timestamp_utc: ISO 8601 timestamp

Flutter also accepts the earlier Gemini example keys temperature and humidity. The app uses local receipt time to detect a stale stream; the sensor timestamp is informational.

## Pi setup

The DHT11 should already be wired and readable through board.D4 (BCM GPIO 4, physical pin 7). Stop the existing print-only reader before starting the server so only one process accesses the DHT GPIO.

From the Pi terminal:

~~~bash
cd ~/dht11_pi
source venv/bin/activate
pip install --upgrade websockets adafruit-circuitpython-dht
~~~

Copy the server file from Windows PowerShell (replace PI-IP with the address from hostname -I):

~~~powershell
scp D:\surveillance_app\pi_sensor\dht11_ws_server.py pi@PI-IP:/home/pi/dht11_pi/dht11_ws_server.py
~~~

If the Pi's Linux username is not pi, replace both pi values with that username and its home path. You can also create the file with nano and paste the contents. Start it:

~~~bash
source ~/dht11_pi/venv/bin/activate
python3 ~/dht11_pi/dht11_ws_server.py
~~~

Keep the process running. It should report that it is listening on port 8765 and print successful readings. Failed reads are sent with status sensor_error and are retried at the next interval.

Find the Pi address with hostname -I. Prefer a DHCP reservation in the router so the address stays the same. Allow inbound TCP 8765 on the Pi firewall if one is enabled.

## Flutter setup

Open ROS2 Control → Settings → Raspberry Pi sensor (direct WebSocket, Method A). Tap **Find Pi on this network** to scan active private IPv4 subnets. The scanner checks hotspot-like adapters first, then other private network adapters, and searches their ARP neighbors for MAC prefix `b8-27-eb`. If found, it fills the URL field; tap Save to connect.

You can also type the endpoint manually:

~~~text
ws://<PI-IP>:8765
~~~

The address can be entered manually instead of using discovery. Save the URL. The Status tab's Raspberry Pi DHT11 card should transition from Connecting to Live and update values every two seconds. Clear the field and save to disable the connection. Discovery identifies the IP each time you press the button; the saved URL remains in the field across app restarts until you discover again or edit it.

The app reconnects every three seconds after disconnection. It reports the last reading age and marks data stale after eight seconds. A connected socket without valid readings is not shown as live data.

## Troubleshooting

- **Connecting/disconnected:** confirm the Pi server is running, both devices are on the same LAN, the IP is correct, and TCP port 8765 is allowed.
- **Pi not found:** confirm Windows and the Pi are connected to the same hotspot, the Pi has MAC prefix `b8-27-eb` on that network interface, and its ARP entry can be learned. Some Pi Wi-Fi/Ethernet adapters use a different MAC prefix; enter the IP manually in that case. The scan is limited to active private IPv4 subnets with at most 1024 addresses.
- **Socket connects, no values:** inspect the Pi server console. Confirm the DHT works with the existing sensor script and the GPIO pin is board.D4.
- **Port already in use:** stop another process using port 8765 or change PORT in the Pi script and the Flutter URL to match.
- **Invalid payload:** check Python package versions and copy the server file exactly. The required JSON keys are listed above.
- **Sensor errors:** occasional DHT11 checksum/timing failures are expected. The server retries on the next interval; persistent errors usually point to wiring, GPIO, or power.
- **Network exposure:** the server uses unencrypted WebSocket without authentication. Use it only on a trusted private LAN; do not expose port 8765 to the internet.

## Manual validation sequence

1. Confirm the existing Pi script reads temperature/humidity, then stop it.
2. Start dht11_ws_server.py and observe successful server readings.
3. From another LAN machine, connect to ws://<PI-IP>:8765 and confirm JSON messages.
4. Set the endpoint in Flutter Settings and save.
5. Confirm the Status card shows fresh values; stop the Pi server and confirm disconnected/stale status; restart it and confirm reconnection.
