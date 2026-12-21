#!/usr/bin/env python3
import asyncio
import json
import logging
from datetime import datetime, timezone

import adafruit_dht
import board
from websockets.asyncio.server import serve

HOST = "0.0.0.0"
PORT = 8765
PUBLISH_INTERVAL_SECONDS = 2.0
dht = adafruit_dht.DHT11(board.D4)
clients = set()
latest = {
    "schema": "dht11.v1",
    "status": "starting",
    "temperature_c": None,
    "humidity_pct": None,
    "timestamp_utc": None,
}


def read_sensor():
    try:
        temperature = dht.temperature
        humidity = dht.humidity
        if temperature is None or humidity is None:
            raise RuntimeError("Sensor returned an empty reading")
        return {
            "schema": "dht11.v1",
            "status": "ok",
            "temperature_c": round(float(temperature), 1),
            "humidity_pct": round(float(humidity), 1),
            "timestamp_utc": datetime.now(timezone.utc).isoformat(),
        }
    except RuntimeError as error:
        return {
            "schema": "dht11.v1",
            "status": "sensor_error",
            "error": str(error),
            "timestamp_utc": datetime.now(timezone.utc).isoformat(),
        }


async def sensor_loop():
    global latest
    while True:
        latest = await asyncio.to_thread(read_sensor)
        message = json.dumps(latest)
        if latest["status"] == "ok":
            logging.info("DHT11: %s C, %s%%", latest["temperature_c"], latest["humidity_pct"])
        else:
            logging.warning("DHT11 read failed: %s", latest.get("error"))
        stale_clients = set()
        for client in tuple(clients):
            try:
                await client.send(message)
            except Exception:
                stale_clients.add(client)
        clients.difference_update(stale_clients)
        await asyncio.sleep(PUBLISH_INTERVAL_SECONDS)


async def handler(websocket):
    clients.add(websocket)
    try:
        await websocket.send(json.dumps(latest))
        async for _message in websocket:
            pass
    finally:
        clients.discard(websocket)


async def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    try:
        async with serve(handler, HOST, PORT, ping_interval=20, ping_timeout=20):
            logging.info("DHT11 WebSocket listening on ws://%s:%s", HOST, PORT)
            await sensor_loop()
    finally:
        dht.exit()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        logging.info("DHT11 WebSocket server stopped")
