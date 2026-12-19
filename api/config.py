import os

TWS_HOST: str = os.getenv("TWS_HOST", "tws")
# IB's default API ports: 7496 live, 7497 paper. TWS_PORT overrides.
TRADING_MODE: str = os.getenv("TRADING_MODE", "live")
TWS_PORT: int = int(os.getenv("TWS_PORT") or (7497 if TRADING_MODE == "paper" else 7496))
TWS_CLIENT_ID: int = int(os.getenv("TWS_CLIENT_ID", "10"))
TWS_TIMEOUT: int = int(os.getenv("TWS_TIMEOUT", "10"))

API_KEY: str = os.getenv("API_KEY", "")
AUTHELIA_INTERNAL_URL: str = os.getenv("AUTHELIA_INTERNAL_URL", "http://authelia:9091")
