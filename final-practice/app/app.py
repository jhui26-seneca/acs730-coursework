"""ACS730 final practice application.

The same shape of JSON API you containerised in Week 4. It listens on port 8000
and answers /healthz. The application itself is correct -- do not change it.
"""
import os

from flask import Flask, jsonify

app = Flask(__name__)

APP_VERSION = os.environ.get("APP_VERSION", "0.1.0")
APP_ENVIRONMENT = os.environ.get("APP_ENVIRONMENT", "unset")
APP_PORT = int(os.environ.get("PORT", "8000"))


@app.get("/")
def index():
    return jsonify(
        service="acs730-web",
        version=APP_VERSION,
        environment=APP_ENVIRONMENT,
    )


@app.get("/healthz")
def healthz():
    return jsonify(status="ok")


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=APP_PORT)
