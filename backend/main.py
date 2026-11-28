import asyncio
import base64
import hashlib
import hmac
import html
import ipaddress
import os
import re
import secrets
import socket
import time
from datetime import datetime, timedelta, timezone
from typing import Any, Optional
from urllib.parse import quote, quote_plus, urlparse

import httpx
from fastapi import Depends, FastAPI, Form, HTTPException, Request, status
from fastapi.responses import HTMLResponse, RedirectResponse
from fastapi.security import HTTPBasic, HTTPBasicCredentials
from sqlalchemy import Boolean, Column, DateTime, Float, Integer, String, Text, create_engine, inspect, text
from sqlalchemy.orm import declarative_base, sessionmaker

# ---------------------------------------------------------------------------
# JhatpatCompare — Production FastAPI Backend + Master Admin Panel (/admin)
# Repository: https://github.com/akashtyagi534-tech/JhatpatCompare-APK
# ---------------------------------------------------------------------------
DATABASE_URL = os.getenv("DATABASE_URL", "sqlite:///./jhatpat_compare.db")
if DATABASE_URL.startswith("postgres://"):
    DATABASE_URL = DATABASE_URL.replace("postgres://", "postgresql://", 1)

connect_args = {"check_same_thread": False} if DATABASE_URL.startswith("sqlite") else {}
engine = create_engine(DATABASE_URL, connect_args=connect_args, pool_pre_ping=True)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)
Base = declarative_base()

UPI_PATTERN = re.compile(r"^[a-zA-Z0-9._-]{2,64}@[a-zA-Z0-9.-]{2,32}$")
PINCODE_PATTERN = re.compile(r"^\d{6}$")
DEVICE_ID_PATTERN = re.compile(r"^[A-Za-z0-9_-]{5,40}$")
AD_REWARD_COOLDOWN_SECONDS = 15


# ---------------------------------------------------------------------------
# SQLAlchemy Database Models
# ---------------------------------------------------------------------------
class AppConfig(Base):
    __tablename__ = "app_config"
    id = Column(Integer, primary_key=True, index=True)

    # Dynamic Price Markup (Default ₹0 flat or custom ₹ / %)
    markup_type = Column(String(16), default="flat")  # "flat" or "percent"
    markup_value = Column(Float, default=0.0)
    fake_mrp_extra = Column(Float, default=0.0)

    # Unified RapidAPI Scrapers & Endpoints
    enable_rapidapi_scraper = Column(Boolean, default=True)
    enable_custom_json_feed = Column(Boolean, default=False)
    grocery_scraper_url = Column(
        String(400),
        default="https://real-time-product-search.p.rapidapi.com/search",
    )
    ecommerce_scraper_url = Column(
        String(400),
        default="https://real-time-amazon-data.p.rapidapi.com/search",
    )
    fashion_scraper_url = Column(
        String(400),
        default="https://real-time-product-search.p.rapidapi.com/search",
    )
    custom_json_feed_url = Column(String(400), default="")

    # Cuelinks Guaranteed Affiliate Commission Wrapper
    cuelinks_pub_id = Column(String(64), default="")

    # Instant Razorpay Checkout
    razorpay_enabled = Column(Boolean, default=False)
    razorpay_key_id = Column(String(120), default="")

    # Incremental Multi-Provider Voucher APIs + Auto Commission Margin + Cheapest Routing
    woohoo_enabled = Column(Boolean, default=False)
    woohoo_base_url = Column(String(300), default="https://sandbox.woohoo.in/rest/v3/catalog/products")
    xoxoday_enabled = Column(Boolean, default=False)
    xoxoday_base_url = Column(String(300), default="https://stagingaccount.xoxoday.com/chef/v1/oauth/api")
    gyftr_enabled = Column(Boolean, default=False)
    gyftr_base_url = Column(String(300), default="https://api.gyftr.com/v1/vouchers")
    voucher_commission_type = Column(String(16), default="fixed_inr")  # "fixed_inr" or "percentage"
    voucher_commission_value = Column(Float, default=2.0)
    cheapest_voucher_routing = Column(Boolean, default=True)

    # AdMob, Web AdSense & Custom Sponsor Banner Controls
    ads_enabled = Column(Boolean, default=True)
    admob_app_id = Column(
        String(120),
        default="ca-app-pub-3940256099942544~3347511713",
    )
    admob_banner_id = Column(
        String(120),
        default="ca-app-pub-3940256099942544/6300978111",
    )
    admob_interstitial_id = Column(
        String(120),
        default="ca-app-pub-3940256099942544/1033173712",
    )
    web_adsense_client_id = Column(String(120), default="")
    web_adsense_slot_id = Column(String(120), default="")
    custom_sponsor_enabled = Column(Boolean, default=False)
    custom_sponsor_title = Column(String(140), default="")
    custom_sponsor_image_url = Column(Text, default="")
    custom_sponsor_click_url = Column(String(500), default="")
    show_ad_before_share = Column(Boolean, default=True)
    reward_per_ad_share = Column(Float, default=2.0)
    referral_bonus = Column(Float, default=10.0)
    min_withdrawal_amount = Column(Float, default=500.0)
    require_referred_friend_order = Column(Boolean, default=True)
    min_referred_orders = Column(Integer, default=1)

    # Write-Only Admin Key Overrides (Server Env Variables always take priority if set)
    rapidapi_key_db = Column(String(256), default="")
    cuelinks_api_key_db = Column(String(256), default="")
    razorpay_key_secret_db = Column(String(256), default="")
    woohoo_api_key_db = Column(String(256), default="")
    xoxoday_api_key_db = Column(String(256), default="")
    gyftr_api_key_db = Column(String(256), default="")
    admin_password_hash = Column(String(256), default="")


class MarketplaceStore(Base):
    __tablename__ = "marketplace_stores"
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(60), unique=True, nullable=False)
    category = Column(String(24), nullable=False)  # "grocery", "fashion", "electronics"
    base_search_url = Column(String(300), nullable=False)
    override_api_url = Column(String(400), default="")
    override_api_key_db = Column(String(256), default="")
    store_markup = Column(Float, default=0.0)
    eta_label = Column(String(32), default="10 mins")
    brand_color = Column(String(16), default="#059669")
    is_active = Column(Boolean, default=True)


class Voucher(Base):
    __tablename__ = "vouchers"
    id = Column(Integer, primary_key=True, index=True)
    brand = Column(String(60), nullable=False)
    title = Column(String(120), nullable=False)
    provider = Column(String(32), default="manual")  # manual, woohoo, xoxoday, gyftr
    actual_value = Column(Float, nullable=False)
    provider_cost = Column(Float, nullable=False)
    selling_price = Column(Float, nullable=False)
    coupon_code = Column(String(80), nullable=False)
    is_sold = Column(Boolean, default=False)
    created_at = Column(DateTime, default=datetime.utcnow)


class UserWallet(Base):
    __tablename__ = "users"
    id = Column(Integer, primary_key=True, index=True)
    device_id = Column(String(40), unique=True, index=True, nullable=False)
    referral_code = Column(String(24), unique=True, index=True, nullable=False)
    referred_by = Column(String(24), nullable=True)
    balance = Column(Float, default=0.0)
    ad_share_count = Column(Integer, default=0)
    referral_count = Column(Integer, default=0)
    referred_orders_count = Column(Integer, default=0)
    last_ad_reward_at = Column(DateTime, nullable=True)
    created_at = Column(DateTime, default=datetime.utcnow)


class WithdrawalRequest(Base):
    __tablename__ = "withdrawals"
    id = Column(Integer, primary_key=True, index=True)
    device_id = Column(String(40), index=True, nullable=False)
    upi_id = Column(String(100), nullable=False)
    amount = Column(Float, nullable=False)
    status = Column(String(20), default="Pending")  # Pending, Approved, Rejected
    created_at = Column(DateTime, default=datetime.utcnow)


Base.metadata.create_all(bind=engine)

app = FastAPI(title="JhatpatCompare SuperApp API", version="2.0.0")
security = HTTPBasic(auto_error=False)


@app.middleware("http")
async def scoped_public_cors(request: Request, call_next):
    response = await call_next(request)
    if request.url.path.startswith("/api/") or request.url.path == "/health":
        response.headers["Access-Control-Allow-Origin"] = "*"
        response.headers["Access-Control-Allow-Methods"] = "GET, POST, OPTIONS"
        response.headers["Access-Control-Allow-Headers"] = "Content-Type, Authorization"
    return response


def ensure_schema_migrations() -> None:
    try:
        cols = {c["name"] for c in inspect(engine).get_columns("app_config")}
        migrations = [
            ("admin_password_hash", "ALTER TABLE app_config ADD COLUMN admin_password_hash VARCHAR(256) DEFAULT ''"),
            ("ads_enabled", "ALTER TABLE app_config ADD COLUMN ads_enabled BOOLEAN DEFAULT TRUE"),
            (
                "admob_app_id",
                "ALTER TABLE app_config ADD COLUMN admob_app_id VARCHAR(120) DEFAULT 'ca-app-pub-3940256099942544~3347511713'",
            ),
            (
                "admob_banner_id",
                "ALTER TABLE app_config ADD COLUMN admob_banner_id VARCHAR(120) DEFAULT 'ca-app-pub-3940256099942544/6300978111'",
            ),
            ("web_adsense_client_id", "ALTER TABLE app_config ADD COLUMN web_adsense_client_id VARCHAR(120) DEFAULT ''"),
            ("web_adsense_slot_id", "ALTER TABLE app_config ADD COLUMN web_adsense_slot_id VARCHAR(120) DEFAULT ''"),
            ("custom_sponsor_enabled", "ALTER TABLE app_config ADD COLUMN custom_sponsor_enabled BOOLEAN DEFAULT FALSE"),
            ("custom_sponsor_title", "ALTER TABLE app_config ADD COLUMN custom_sponsor_title VARCHAR(140) DEFAULT ''"),
            ("custom_sponsor_image_url", "ALTER TABLE app_config ADD COLUMN custom_sponsor_image_url TEXT DEFAULT ''"),
            ("custom_sponsor_click_url", "ALTER TABLE app_config ADD COLUMN custom_sponsor_click_url VARCHAR(500) DEFAULT ''"),
        ]
        for col_name, ddl in migrations:
            if col_name not in cols:
                try:
                    with engine.begin() as conn:
                        conn.execute(text(ddl))
                except Exception:
                    pass
    except Exception:
        pass


def init_db() -> None:
    ensure_schema_migrations()
    db = SessionLocal()
    try:
        if not db.query(AppConfig).first():
            db.add(AppConfig())

        if db.query(MarketplaceStore).count() == 0:
            db.add_all(
                [
                    # 10-Min Quick Commerce Grocery Stores
                    MarketplaceStore(
                        name="Blinkit",
                        category="grocery",
                        base_search_url="https://blinkit.com/s/?q=",
                        eta_label="10 mins",
                        brand_color="#F8CB46",
                    ),
                    MarketplaceStore(
                        name="Zepto",
                        category="grocery",
                        base_search_url="https://www.zeptonow.com/search?query=",
                        eta_label="10 mins",
                        brand_color="#7C3AED",
                    ),
                    MarketplaceStore(
                        name="BigBasket",
                        category="grocery",
                        base_search_url="https://www.bigbasket.com/ps/?q=",
                        eta_label="Same Day",
                        brand_color="#65A30D",
                    ),
                    MarketplaceStore(
                        name="Flipkart Minutes",
                        category="grocery",
                        base_search_url="https://www.flipkart.com/search?q=",
                        eta_label="12 mins",
                        brand_color="#2563EB",
                    ),
                    # Shopping & Electronics Stores
                    MarketplaceStore(
                        name="Amazon",
                        category="electronics",
                        base_search_url="https://www.amazon.in/s?k=",
                        eta_label="1-2 Days",
                        brand_color="#EA580C",
                    ),
                    MarketplaceStore(
                        name="Flipkart",
                        category="electronics",
                        base_search_url="https://www.flipkart.com/search?q=",
                        eta_label="1-2 Days",
                        brand_color="#1D4ED8",
                    ),
                    # Fashion & Clothes Stores
                    MarketplaceStore(
                        name="Myntra",
                        category="fashion",
                        base_search_url="https://www.myntra.com/",
                        eta_label="2-3 Days",
                        brand_color="#DB2777",
                    ),
                    MarketplaceStore(
                        name="Meesho",
                        category="fashion",
                        base_search_url="https://www.meesho.com/search?q=",
                        eta_label="3-4 Days",
                        brand_color="#9333EA",
                    ),
                ]
            )

        if db.query(Voucher).count() == 0:
            db.add_all(
                [
                    Voucher(
                        brand="Blinkit",
                        title="₹100 Instant Grocery Voucher",
                        provider="manual",
                        actual_value=100,
                        provider_cost=92,
                        selling_price=94,
                        coupon_code="BLK-9928-X82A",
                    ),
                    Voucher(
                        brand="Zepto",
                        title="₹250 Zepto Cash Gift Card",
                        provider="manual",
                        actual_value=250,
                        provider_cost=232,
                        selling_price=235,
                        coupon_code="ZPT-7712-M10P",
                    ),
                    Voucher(
                        brand="Amazon",
                        title="₹500 Amazon Pay e-Gift Card",
                        provider="woohoo",
                        actual_value=500,
                        provider_cost=485,
                        selling_price=489,
                        coupon_code="AMZ-5521-K90L",
                    ),
                    Voucher(
                        brand="Myntra",
                        title="₹500 Myntra Fashion Gift Card",
                        provider="gyftr",
                        actual_value=500,
                        provider_cost=462,
                        selling_price=468,
                        coupon_code="MYN-8314-Q27V",
                    ),
                    Voucher(
                        brand="Flipkart",
                        title="₹250 Flipkart e-Gift Voucher",
                        provider="xoxoday",
                        actual_value=250,
                        provider_cost=238,
                        selling_price=242,
                        coupon_code="FLK-6190-W44N",
                    ),
                    Voucher(
                        brand="BigBasket",
                        title="₹500 BigBasket Pantry Pass",
                        provider="manual",
                        actual_value=500,
                        provider_cost=465,
                        selling_price=470,
                        coupon_code="BBK-4410-Q92R",
                    ),
                ]
            )

        db.commit()
    finally:
        db.close()


init_db()


# ---------------------------------------------------------------------------
# Security, Secret Resolution & SSRF Helpers
# ---------------------------------------------------------------------------
def resolve_secret(env_name: str, db_fallback: Optional[str]) -> str:
    env_val = os.getenv(env_name, "").strip()
    if env_val:
        return env_val
    return (db_fallback or "").strip()


def hash_admin_password(password: str) -> str:
    salt = secrets.token_bytes(16)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, 200_000)
    return f"{salt.hex()}:{dk.hex()}"


def verify_admin_password_hash(password: str, stored_hash: str) -> bool:
    if not stored_hash or ":" not in stored_hash:
        return False
    try:
        salt_hex, dk_hex = stored_hash.split(":", 1)
        salt = bytes.fromhex(salt_hex)
        expected = bytes.fromhex(dk_hex)
        computed = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, 200_000)
        return hmac.compare_digest(computed, expected)
    except Exception:
        return False


def get_active_admin_secret() -> tuple[str, str, str]:
    """Returns (expected_username, env_password, db_password_hash)."""
    expected_user = os.getenv("ADMIN_USERNAME", "admin")
    env_pass = os.getenv("ADMIN_PASSWORD", "").strip()
    if env_pass:
        return expected_user, env_pass, ""
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        stored_hash = (cfg.admin_password_hash or "").strip() if cfg else ""
    finally:
        db.close()
    return expected_user, "", stored_hash


def check_admin_password(password: str, env_pass: str, stored_hash: str) -> bool:
    if env_pass:
        return secrets.compare_digest(password.encode("utf-8"), env_pass.encode("utf-8"))
    if stored_hash:
        return verify_admin_password_hash(password, stored_hash)
    return False


def create_admin_session_token(username: str, signing_material: str) -> str:
    exp = int(time.time()) + 86400
    payload = f"{username}:{exp}"
    sig = hmac.new(signing_material.encode("utf-8"), payload.encode("utf-8"), hashlib.sha256).hexdigest()
    raw = f"{payload}:{sig}".encode("utf-8")
    return base64.urlsafe_b64encode(raw).decode("ascii")


def verify_admin_session_token(token: str, expected_user: str, signing_material: str) -> bool:
    try:
        decoded = base64.urlsafe_b64decode(token.encode("ascii")).decode("utf-8")
        parts = decoded.split(":")
        if len(parts) != 3:
            return False
        user, exp_str, sig = parts
        if int(exp_str) < int(time.time()):
            return False
        if not secrets.compare_digest(user.encode("utf-8"), expected_user.encode("utf-8")):
            return False
        expected_sig = hmac.new(
            signing_material.encode("utf-8"), f"{user}:{exp_str}".encode("utf-8"), hashlib.sha256
        ).hexdigest()
        return hmac.compare_digest(sig, expected_sig)
    except Exception:
        return False


def verify_admin(
    request: Request,
    credentials: Optional[HTTPBasicCredentials] = Depends(security),
) -> str:
    expected_user, env_pass, stored_hash = get_active_admin_secret()
    signing_material = env_pass or stored_hash
    if not signing_material:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Admin password not configured yet. Set ADMIN_PASSWORD in Railway or complete one-time setup in the app.",
        )

    auth_header = request.headers.get("authorization", "").strip()
    if auth_header.lower().startswith("bearer "):
        token = auth_header[7:].strip()
        if verify_admin_session_token(token, expected_user, signing_material):
            return expected_user
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Admin session expired or invalid. Please log in again.",
        )

    if credentials is not None:
        user_ok = secrets.compare_digest(credentials.username.encode("utf-8"), expected_user.encode("utf-8"))
        pass_ok = check_admin_password(credentials.password, env_pass, stored_hash)
        if user_ok and pass_ok:
            return credentials.username

    raise HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Invalid admin credentials.",
        headers={"WWW-Authenticate": "Basic"},
    )


def is_safe_http_url(raw_url: str) -> bool:
    try:
        parsed = urlparse(raw_url)
        return parsed.scheme in ("https", "http") and bool(parsed.netloc)
    except Exception:
        return False


def is_safe_sponsor_image_src(raw: str) -> bool:
    trimmed = (raw or "").strip()
    if not trimmed:
        return True
    if trimmed.startswith("data:image/"):
        return bool(
            re.match(r"^data:image/(png|jpeg|jpg|webp|gif);base64,[A-Za-z0-9+/=]+$", trimmed, flags=re.I)
            and len(trimmed) <= 1_400_000
        )
    return is_safe_http_url(trimmed) and len(trimmed) <= 1000


def is_safe_public_https_url(raw_url: str) -> bool:
    try:
        parsed = urlparse(raw_url)
        if parsed.scheme != "https" or not parsed.hostname:
            return False
        host = parsed.hostname.lower()
        if host == "localhost" or host.endswith(".local") or host.endswith(".internal"):
            return False
        infos = socket.getaddrinfo(host, None)
        for info in infos:
            ip = ipaddress.ip_address(info[4][0])
            if (
                ip.is_private
                or ip.is_loopback
                or ip.is_link_local
                or ip.is_reserved
                or ip.is_multicast
            ):
                return False
        return True
    except Exception:
        return False


def wrap_cuelinks_affiliate_url(target_url: str, cfg: AppConfig) -> str:
    """Wraps every outgoing store link in Cuelinks redirector so 100% of orders credit commission."""
    if not is_safe_http_url(target_url):
        return ""
    pub_id = (os.getenv("CUELINKS_PUB_ID", "").strip() or (cfg.cuelinks_pub_id or "").strip())
    if not pub_id:
        return target_url
    encoded = quote(target_url, safe="")
    return f"https://linksredirect.com/?pub_id={quote_plus(pub_id)}&source=linkkit&url={encoded}"


def apply_price_markup(base_price: float, cfg: AppConfig, store_markup: float = 0.0) -> tuple[float, float]:
    if cfg.markup_type == "percent":
        selling = base_price + (base_price * (cfg.markup_value / 100.0)) + store_markup
    else:
        selling = base_price + cfg.markup_value + store_markup
    mrp_extra = cfg.fake_mrp_extra if cfg.fake_mrp_extra > 0 else round(max(3.0, selling * 0.12), 2)
    mrp = selling + mrp_extra
    return round(mrp, 2), round(selling, 2)


def compute_voucher_selling_price(provider_cost: float, actual_value: float, cfg: AppConfig) -> float:
    if cfg.voucher_commission_type == "percentage":
        price = provider_cost + (provider_cost * (cfg.voucher_commission_value / 100.0))
    else:
        price = provider_cost + cfg.voucher_commission_value
    return round(min(actual_value, max(1.0, price)), 2)


# ---------------------------------------------------------------------------
# All-in-One Product Catalog Fallback (Quick Commerce + Fashion + Electronics)
# ---------------------------------------------------------------------------
ALL_IN_ONE_CATALOG = [
    # Morning Essentials
    {
        "keywords": ("milk", "amul milk", "toned milk", "taaza", "doodh"),
        "category": "grocery",
        "title": "Amul Taaza Toned Milk · 500 ml Pouch",
        "image_query": "milk glass bottle dairy",
        "rates": {"Blinkit": 27.0, "Zepto": 28.0, "BigBasket": 27.5, "Flipkart Minutes": 26.5},
    },
    {
        "keywords": ("bread", "white bread", "brown bread", "harvest gold", "britannia bread"),
        "category": "grocery",
        "title": "Harvest Gold Fresh White Bread · 400 g Pack",
        "image_query": "sliced white bread loaf",
        "rates": {"Blinkit": 45.0, "Zepto": 43.0, "BigBasket": 44.0, "Flipkart Minutes": 42.0},
    },
    {
        "keywords": ("eggs", "egg", "white eggs", "farm fresh eggs"),
        "category": "grocery",
        "title": "Farm Fresh White Eggs · 12 Pieces Tray",
        "image_query": "Eggs as food",
        "rates": {"Blinkit": 92.0, "Zepto": 89.0, "BigBasket": 88.0, "Flipkart Minutes": 86.0},
    },
    {
        "keywords": ("butter", "amul butter", "salted butter"),
        "category": "grocery",
        "title": "Amul Pasteurised Salted Butter · 100 g Pack",
        "image_query": "Butter dish",
        "rates": {"Blinkit": 58.0, "Zepto": 57.0, "BigBasket": 58.0, "Flipkart Minutes": 56.0},
    },
    {
        "keywords": ("tea", "coffee", "tea/coffee", "chai", "tata tea", "red label", "nescafe"),
        "category": "grocery",
        "title": "Tata Tea Gold Assam Leaf Tea · 250 g",
        "image_query": "Masala chai",
        "rates": {"Blinkit": 158.0, "Zepto": 152.0, "BigBasket": 149.0, "Flipkart Minutes": 147.0, "Amazon": 155.0},
    },
    {
        "keywords": ("poha", "flattened rice", "thick poha"),
        "category": "grocery",
        "title": "Tata Sampann High Fibre Thick Poha · 500 g",
        "image_query": "Poha Indian breakfast dish",
        "rates": {"Blinkit": 54.0, "Zepto": 51.0, "BigBasket": 49.0, "Flipkart Minutes": 48.0, "Amazon": 55.0},
    },
    {
        "keywords": ("fruits", "fruit", "shimla apple", "apples", "fresh fruits"),
        "category": "grocery",
        "title": "Fresh Shimla Royal Gala Apples · 1 kg Pack",
        "image_query": "fresh red apples fruit",
        "rates": {"Blinkit": 179.0, "Zepto": 168.0, "BigBasket": 164.0, "Flipkart Minutes": 169.0},
    },
    # Afternoon / Lunch & Kitchen Staples
    {
        "keywords": ("dal", "toor dal", "moong dal", "arhar dal", "lentils"),
        "category": "grocery",
        "title": "Tata Sampann Unpolished Toor Dal · 1 kg",
        "image_query": "toor dal yellow lentils",
        "rates": {"Blinkit": 184.0, "Zepto": 178.0, "BigBasket": 174.0, "Flipkart Minutes": 172.0, "Amazon": 189.0},
    },
    {
        "keywords": ("basmati rice", "rice", "india gate", "daawat"),
        "category": "grocery",
        "title": "India Gate Classic Basmati Rice · 1 kg",
        "image_query": "Basmati",
        "rates": {"Blinkit": 168.0, "Zepto": 162.0, "BigBasket": 159.0, "Flipkart Minutes": 157.0, "Amazon": 165.0},
    },
    {
        "keywords": ("atta", "aashirvaad", "wheat flour", "chakki"),
        "category": "grocery",
        "title": "Aashirvaad Shudh Chakki Whole Wheat Atta · 5 kg",
        "image_query": "Atta flour",
        "rates": {"Blinkit": 238.0, "Zepto": 232.0, "BigBasket": 229.0, "Flipkart Minutes": 225.0, "Amazon": 244.0},
    },
    {
        "keywords": ("mustard oil", "sunflower oil", "fortune oil", "cooking oil"),
        "category": "grocery",
        "title": "Fortune Sunlite Refined Sunflower Oil · 1 L Pouch",
        "image_query": "Cooking oil",
        "rates": {"Blinkit": 138.0, "Zepto": 134.0, "BigBasket": 131.0, "Flipkart Minutes": 133.0, "Amazon": 139.0},
    },
    {
        "keywords": ("paneer", "malai paneer", "fresh paneer", "cottage cheese"),
        "category": "grocery",
        "title": "Amul Malai Fresh Paneer · 200 g Pack",
        "image_query": "Paneer",
        "rates": {"Blinkit": 92.0, "Zepto": 89.0, "BigBasket": 90.0, "Flipkart Minutes": 87.0},
    },
    {
        "keywords": ("curd", "dahi", "yogurt", "amul masti"),
        "category": "grocery",
        "title": "Amul Masti Fresh Pouch Dahi Curd · 400 g",
        "image_query": "Dahi curd",
        "rates": {"Blinkit": 36.0, "Zepto": 35.0, "BigBasket": 35.0, "Flipkart Minutes": 34.0},
    },
    {
        "keywords": ("cold drinks", "cold drink", "coca cola", "coke", "pepsi", "soft drink"),
        "category": "grocery",
        "title": "Coca-Cola Original Taste Soft Drink · 750 ml",
        "image_query": "Coca-Cola",
        "rates": {"Blinkit": 42.0, "Zepto": 40.0, "BigBasket": 41.0, "Flipkart Minutes": 39.0},
    },
    # Evening Cravings & Snacks
    {
        "keywords": ("snacks", "chips", "lays", "lay's", "potato chips"),
        "category": "grocery",
        "title": "Lay's India's Magic Masala Potato Chips · 90 g",
        "image_query": "Potato chip",
        "rates": {"Blinkit": 48.0, "Zepto": 45.0, "BigBasket": 46.0, "Flipkart Minutes": 44.0},
    },
    {
        "keywords": ("biscuits", "biscuit", "butter biscuits", "cookies", "good day", "parle"),
        "category": "grocery",
        "title": "Britannia Good Day Cashew Butter Biscuits · 200 g",
        "image_query": "Digestive biscuit",
        "rates": {"Blinkit": 42.0, "Zepto": 39.0, "BigBasket": 40.0, "Flipkart Minutes": 38.0, "Amazon": 41.0},
    },
    {
        "keywords": ("maggi", "noodles", "instant noodles", "yippee"),
        "category": "grocery",
        "title": "Maggi 2-Minute Masala Instant Noodles · Pack of 4",
        "image_query": "Instant noodles",
        "rates": {"Blinkit": 56.0, "Zepto": 54.0, "BigBasket": 55.0, "Flipkart Minutes": 52.0, "Amazon": 58.0},
    },
    {
        "keywords": ("namkeen", "bhujia", "haldiram", "sev"),
        "category": "grocery",
        "title": "Haldiram's Classic Aloo Bhujia Namkeen · 400 g",
        "image_query": "Bikaneri bhujia",
        "rates": {"Blinkit": 108.0, "Zepto": 102.0, "BigBasket": 104.0, "Flipkart Minutes": 99.0, "Amazon": 110.0},
    },
    {
        "keywords": ("samosa", "frozen samosa", "frozen snacks", "samosa/frozen snacks", "mccain", "french fries"),
        "category": "grocery",
        "title": "McCain Crispy Punjabi Samosa & Frozen Snacks · 360 g",
        "image_query": "Samosa",
        "rates": {"Blinkit": 145.0, "Zepto": 138.0, "BigBasket": 139.0, "Flipkart Minutes": 134.0},
    },
    # Dinner & Late Night Essentials
    {
        "keywords": ("ice cream", "vanilla ice cream", "kwality", "amul ice cream"),
        "category": "grocery",
        "title": "Amul Real Milk Classic Vanilla Ice Cream · 750 ml Tub",
        "image_query": "Ice cream",
        "rates": {"Blinkit": 165.0, "Zepto": 158.0, "BigBasket": 160.0, "Flipkart Minutes": 154.0},
    },
    {
        "keywords": ("chocolates", "chocolate", "dairy milk", "dairy milk chocolates", "cadbury", "silk"),
        "category": "grocery",
        "title": "Cadbury Dairy Milk Silk Chocolate Bar · 150 g",
        "image_query": "Chocolate bar",
        "rates": {"Blinkit": 185.0, "Zepto": 176.0, "BigBasket": 179.0, "Flipkart Minutes": 172.0, "Amazon": 182.0},
    },
    {
        "keywords": ("ready-to-eat", "ready to eat", "ready-to-eat meals", "mtr", "dal makhani", "instant meal"),
        "category": "grocery",
        "title": "MTR Ready-to-Eat Dal Makhani Meal · 300 g Pouch",
        "image_query": "Dal makhani",
        "rates": {"Blinkit": 125.0, "Zepto": 118.0, "BigBasket": 119.0, "Flipkart Minutes": 115.0, "Amazon": 122.0},
    },
    # Fashion & Electronics Staples
    {
        "keywords": ("t-shirt", "tshirt", "polo tee", "men's t-shirt"),
        "category": "fashion",
        "title": "Solid Cotton Slim Fit Polo Men's T-Shirt",
        "image_query": "t-shirt apparel",
        "rates": {"Myntra": 449.0, "Meesho": 299.0, "Amazon": 399.0, "Flipkart": 379.0},
    },
    {
        "keywords": ("kurta", "kurti"),
        "category": "fashion",
        "title": "Pure Cotton Straight Casual Kurta",
        "image_query": "indian kurta clothing",
        "rates": {"Myntra": 699.0, "Meesho": 429.0, "Amazon": 589.0, "Flipkart": 549.0},
    },
    {
        "keywords": ("sneakers", "running shoes"),
        "category": "fashion",
        "title": "Lightweight Mesh Cushion Running Sneakers",
        "image_query": "running sneakers shoes",
        "rates": {"Myntra": 1299.0, "Meesho": 749.0, "Amazon": 1099.0, "Flipkart": 999.0},
    },
    {
        "keywords": ("earbuds", "tws", "bluetooth earbuds", "airpods"),
        "category": "electronics",
        "title": "ANC True Wireless Bluetooth 5.3 Earbuds (40H Playback)",
        "image_query": "wireless earbuds headphones",
        "rates": {"Amazon": 1199.0, "Flipkart": 1149.0, "Blinkit": 1299.0, "Zepto": 1249.0, "Meesho": 899.0},
    },
]

TIME_SLOTS_CONFIG: dict[str, dict[str, Any]] = {
    "morning": {
        "label": "Morning Essentials ☀️",
        "headline": "🔥 Trending Now for Morning · Best Deals Near You (Pincode {pincode})",
        "subheadline": "Fresh breakfast essentials compared live across Zepto, Blinkit, Flipkart Minutes & BigBasket",
        "default_query": "Amul Milk 500ml",
        "chips": [
            {"label": "Milk", "query": "Amul Milk 500ml", "category": "grocery"},
            {"label": "Bread", "query": "White Bread 400g", "category": "grocery"},
            {"label": "Eggs", "query": "Farm Fresh Eggs 12 pcs", "category": "grocery"},
            {"label": "Butter", "query": "Amul Butter 100g", "category": "grocery"},
            {"label": "Tea/Coffee", "query": "Tata Tea Gold 250g", "category": "grocery"},
            {"label": "Poha", "query": "Thick Poha 500g", "category": "grocery"},
            {"label": "Fruits", "query": "Fresh Fruits Shimla Apples", "category": "grocery"},
        ],
    },
    "afternoon": {
        "label": "Lunch & Kitchen Staples 🍛",
        "headline": "🍛 Best Lunch Deals Near You (Pincode {pincode})",
        "subheadline": "Top kitchen staples & midday essentials ranked cheapest-first across quick-commerce stores",
        "default_query": "Toor Dal 1kg",
        "chips": [
            {"label": "Dal", "query": "Toor Dal 1kg", "category": "grocery"},
            {"label": "Basmati Rice", "query": "Basmati Rice 1kg", "category": "grocery"},
            {"label": "Atta", "query": "Aashirvaad Atta 5kg", "category": "grocery"},
            {"label": "Cooking Oil", "query": "Fortune Cooking Oil 1L", "category": "grocery"},
            {"label": "Paneer", "query": "Fresh Paneer 200g", "category": "grocery"},
            {"label": "Curd", "query": "Amul Dahi Curd 400g", "category": "grocery"},
            {"label": "Cold Drinks", "query": "Cold Drinks Coca Cola", "category": "grocery"},
        ],
    },
    "evening": {
        "label": "Evening Cravings ☕",
        "headline": "🔥 Trending Now for Evening Snacks · Deals Near You (Pincode {pincode})",
        "subheadline": "Chai-time snacks, instant noodles & crispy bites delivered in 10 minutes at the lowest price",
        "default_query": "Maggi Noodles",
        "chips": [
            {"label": "Snacks", "query": "Potato Chips Snacks", "category": "grocery"},
            {"label": "Biscuits", "query": "Butter Biscuits", "category": "grocery"},
            {"label": "Maggi", "query": "Maggi Noodles", "category": "grocery"},
            {"label": "Namkeen", "query": "Haldiram Namkeen Bhujia", "category": "grocery"},
            {"label": "Tea", "query": "Tata Tea Gold 250g", "category": "grocery"},
            {"label": "Samosa/Frozen Snacks", "query": "Frozen Samosa Snacks", "category": "grocery"},
        ],
    },
    "night": {
        "label": "Dinner & Late Night Essentials 🌙",
        "headline": "🌙 Dinner & Late Night Deals Near You (Pincode {pincode})",
        "subheadline": "Dinner staples, desserts & late-night cravings compared across 10-minute delivery stores",
        "default_query": "Fresh Paneer 200g",
        "chips": [
            {"label": "Atta", "query": "Aashirvaad Atta 5kg", "category": "grocery"},
            {"label": "Rice", "query": "Basmati Rice 1kg", "category": "grocery"},
            {"label": "Dal", "query": "Toor Dal 1kg", "category": "grocery"},
            {"label": "Paneer", "query": "Fresh Paneer 200g", "category": "grocery"},
            {"label": "Ice Cream", "query": "Vanilla Ice Cream", "category": "grocery"},
            {"label": "Chocolates", "query": "Dairy Milk Chocolates", "category": "grocery"},
            {"label": "Ready-to-Eat Meals", "query": "Ready to Eat Dal Makhani", "category": "grocery"},
        ],
    },
}


def get_ist_time_context() -> tuple[str, str]:
    ist_tz = timezone(timedelta(hours=5, minutes=30))
    now_ist = datetime.now(ist_tz)
    total_mins = now_ist.hour * 60 + now_ist.minute
    if 300 <= total_mins < 690:
        slot = "morning"
    elif 690 <= total_mins < 990:
        slot = "afternoon"
    elif 990 <= total_mins < 1170:
        slot = "evening"
    else:
        slot = "night"
    h12 = 12 if (now_ist.hour % 12 == 0) else (now_ist.hour % 12)
    ampm = "PM" if now_ist.hour >= 12 else "AM"
    return slot, f"{h12}:{now_ist.minute:02d} {ampm} IST"

DYNAMIC_IMAGE_CACHE: dict[str, str] = {}
MAX_IMAGE_CACHE = 400


def matches_whole_keyword(query_lower: str, keyword: str) -> bool:
    return bool(re.search(rf"(?:^|\b|\s){re.escape(keyword)}(?:$|\b|\s)", query_lower))


def find_best_catalog_match(query_lower: str) -> Optional[dict[str, Any]]:
    best = None
    best_score = 0
    for entry in ALL_IN_ONE_CATALOG:
        entry_score = 0
        for kw in entry["keywords"]:
            if matches_whole_keyword(query_lower, kw) and len(kw) > entry_score:
                entry_score = len(kw)
        if entry_score > best_score:
            best_score = entry_score
            best = entry
    return best


def simplify_image_query(raw_query: str) -> str:
    cleaned = re.sub(r"\b\d+\s*(ml|l|ltr|kg|g|gm|gms|pcs|pack|inch|gb|tb|w|mah)\b", " ", raw_query, flags=re.I)
    cleaned = re.sub(r"[^\w\s-]", " ", cleaned)
    return re.sub(r"\s+", " ", cleaned).strip()


async def fetch_wikipedia_thumbnail(client: httpx.AsyncClient, search_term: str) -> str:
    if not search_term:
        return ""
    try:
        resp = await client.get(
            "https://en.wikipedia.org/w/api.php",
            params={
                "action": "query",
                "generator": "search",
                "gsrsearch": search_term,
                "gsrlimit": "4",
                "prop": "pageimages",
                "piprop": "thumbnail",
                "pithumbsize": "400",
                "format": "json",
            },
            headers={"User-Agent": "JhatpatCompare/2.0 (https://jhatpatcompare.app)"},
        )
        if resp.status_code != 200:
            return ""
        pages = resp.json().get("query", {}).get("pages", {})
        sorted_pages = sorted(pages.values(), key=lambda p: p.get("index", 99))
        svg_fallback = ""
        for p in sorted_pages:
            src = str(p.get("thumbnail", {}).get("source") or "")
            if not src or not is_safe_http_url(src):
                continue
            if ".svg" not in src.lower():
                return src
            if not svg_fallback:
                svg_fallback = src
        return svg_fallback
    except Exception:
        return ""


async def fetch_wikimedia_commons_image(client: httpx.AsyncClient, search_term: str) -> str:
    if not search_term:
        return ""
    try:
        resp = await client.get(
            "https://commons.wikimedia.org/w/api.php",
            params={
                "action": "query",
                "generator": "search",
                "gsrnamespace": "6",
                "gsrsearch": search_term,
                "gsrlimit": "4",
                "prop": "imageinfo",
                "iiprop": "url",
                "iiurlwidth": "400",
                "format": "json",
            },
            headers={"User-Agent": "JhatpatCompare/2.0 (https://jhatpatcompare.app)"},
        )
        if resp.status_code != 200:
            return ""
        pages = resp.json().get("query", {}).get("pages", {})
        sorted_pages = sorted(pages.values(), key=lambda p: p.get("index", 99))
        for p in sorted_pages:
            infos = p.get("imageinfo") or []
            if infos and isinstance(infos[0], dict):
                src = str(infos[0].get("thumburl") or infos[0].get("url") or "")
                if src and is_safe_http_url(src) and re.search(r"\.(jpe?g|png|webp)(\?|$)", src, flags=re.I):
                    return src
        return ""
    except Exception:
        return ""


async def resolve_dynamic_product_image(query: str, category: str = "all") -> str:
    clean = query.strip()
    if not clean:
        return ""
    cache_key = f"{clean.lower()}::{category}"
    if cache_key in DYNAMIC_IMAGE_CACHE:
        return DYNAMIC_IMAGE_CACHE[cache_key]

    resolved = ""
    try:
        async with httpx.AsyncClient(timeout=4.0, follow_redirects=True) as client:
            # 1. Pexels API (if PEXELS_API_KEY configured)
            pexels_key = os.getenv("PEXELS_API_KEY", "").strip()
            if not resolved and pexels_key:
                try:
                    p_resp = await client.get(
                        "https://api.pexels.com/v1/search",
                        params={"query": clean, "per_page": "1"},
                        headers={"Authorization": pexels_key},
                    )
                    if p_resp.status_code == 200:
                        photos = p_resp.json().get("photos") or []
                        cand = str((photos[0].get("src") or {}).get("medium") or "") if photos else ""
                        if cand and is_safe_http_url(cand):
                            resolved = cand
                except Exception:
                    pass

            # 2. Optional Unsplash API
            unsplash_key = os.getenv("UNSPLASH_ACCESS_KEY", "").strip()
            if not resolved and unsplash_key:
                try:
                    u_resp = await client.get(
                        "https://api.unsplash.com/search/photos",
                        params={"query": clean, "per_page": "1", "orientation": "squarish"},
                        headers={"Authorization": f"Client-ID {unsplash_key}"},
                    )
                    if u_resp.status_code == 200:
                        items = u_resp.json().get("results") or []
                        cand = str((items[0].get("urls") or {}).get("small") or "") if items else ""
                        if cand and is_safe_http_url(cand):
                            resolved = cand
                except Exception:
                    pass

            # 3. Zero-key real dynamic photo resolver via Wikipedia & Wikimedia Commons
            simplified = simplify_image_query(clean)
            if not resolved:
                resolved = await fetch_wikipedia_thumbnail(client, simplified or clean)
            if not resolved and simplified and " " in simplified:
                words = [w for w in simplified.split(" ") if len(w) >= 3]
                tail = " ".join(words[-2:])
                if tail and tail != simplified:
                    resolved = await fetch_wikipedia_thumbnail(client, tail)
            if not resolved:
                resolved = await fetch_wikimedia_commons_image(client, simplified or clean)
    except Exception:
        resolved = ""

    if len(DYNAMIC_IMAGE_CACHE) >= MAX_IMAGE_CACHE:
        DYNAMIC_IMAGE_CACHE.pop(next(iter(DYNAMIC_IMAGE_CACHE)))
    DYNAMIC_IMAGE_CACHE[cache_key] = resolved
    return resolved


def detect_query_category(query: str, requested_category: str) -> str:
    if requested_category in ("grocery", "fashion", "electronics"):
        return requested_category
    matched = find_best_catalog_match(query.lower())
    return matched["category"] if matched else "all"


def build_store_search_url(store: MarketplaceStore, query: str, pincode: str) -> str:
    if store.name.lower() == "myntra":
        slug = re.sub(r"[^a-z0-9]+", "-", query.lower()).strip("-") or "shirts"
        return f"{store.base_search_url.rstrip('/')}/{slug}"
    sep = "&" if "?" in store.base_search_url else "?"
    return f"{store.base_search_url}{quote_plus(query)}{sep}pincode={pincode}"


async def fetch_rapidapi_items(
    endpoint_url: str,
    api_key: str,
    query: str,
    pincode: str,
    category: str,
    cfg: AppConfig,
) -> list[dict[str, Any]]:
    if not endpoint_url or not api_key or not is_safe_public_https_url(endpoint_url):
        return []
    parsed = urlparse(endpoint_url)
    extracted: list[dict[str, Any]] = []
    try:
        async with httpx.AsyncClient(timeout=6.0, follow_redirects=False) as client:
            resp = await client.get(
                endpoint_url,
                params={"q": query, "query": query, "country": "IN", "pincode": pincode, "limit": "5"},
                headers={
                    "x-rapidapi-key": api_key,
                    "x-rapidapi-host": parsed.hostname or "",
                },
            )
            if resp.status_code != 200 or len(resp.content) > 1_000_000:
                return []
            payload = resp.json()
            raw_list = []
            if isinstance(payload, dict):
                data_block = payload.get("data")
                if isinstance(data_block, list):
                    raw_list = data_block
                elif isinstance(data_block, dict):
                    raw_list = data_block.get("products") or data_block.get("items") or []
            elif isinstance(payload, list):
                raw_list = payload

            for item in raw_list[:6]:
                if not isinstance(item, dict):
                    continue
                offer = item.get("offer") if isinstance(item.get("offer"), dict) else {}
                raw_price = str(
                    offer.get("price")
                    or item.get("product_price")
                    or item.get("price")
                    or ""
                )
                num_str = re.sub(r"[^0-9.]", "", raw_price.replace(",", ""))
                try:
                    base_price = float(num_str)
                except ValueError:
                    continue
                if base_price <= 0:
                    continue

                mrp, selling = apply_price_markup(base_price, cfg)
                raw_img = str(
                    item.get("product_photo")
                    or (item.get("product_photos")[0] if isinstance(item.get("product_photos"), list) and item.get("product_photos") else "")
                    or item.get("image_url")
                    or item.get("image")
                    or item.get("thumbnail")
                    or ""
                )
                raw_url = str(
                    offer.get("offer_page_url")
                    or item.get("product_url")
                    or item.get("product_page_url")
                    or item.get("url")
                    or ""
                )
                store_name = str(offer.get("store_name") or item.get("store") or item.get("platform") or "Live Store")[:60]
                prod_title = str(item.get("product_title") or item.get("name") or query)[:140]
                resolved_img = raw_img if is_safe_http_url(raw_img) else await resolve_dynamic_product_image(prod_title, category)
                extracted.append(
                    {
                        "platform": store_name,
                        "category": category,
                        "product_name": prod_title,
                        "image_url": resolved_img,
                        "mrp": mrp,
                        "selling_price": selling,
                        "savings": round(max(0.0, mrp - selling), 2),
                        "affiliate_url": wrap_cuelinks_affiliate_url(raw_url, cfg) if is_safe_http_url(raw_url) else "",
                        "delivery_time": str(item.get("delivery") or "Live Offer")[:30],
                        "brand_color": "#059669",
                        "source": "rapidapi",
                    }
                )
    except Exception:
        return []
    return extracted


# ---------------------------------------------------------------------------
# Consumer API Endpoints (Zero-Login Architecture)
# ---------------------------------------------------------------------------
@app.get("/health")
def health_check():
    return {"status": "ok", "app": "JhatpatCompare", "repo": "akashtyagi534-tech/JhatpatCompare-APK"}


DEFAULT_TEST_ADMOB_APP_ID = "ca-app-pub-3940256099942544~3347511713"
DEFAULT_TEST_ADMOB_BANNER_ID = "ca-app-pub-3940256099942544/6300978111"
DEFAULT_TEST_ADMOB_INTERSTITIAL_ID = "ca-app-pub-3940256099942544/1033173712"


@app.get("/api/ads/config")
def get_ads_config():
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        ads_enabled = True if cfg.ads_enabled is None else bool(cfg.ads_enabled)
        app_id = (cfg.admob_app_id or "").strip() or DEFAULT_TEST_ADMOB_APP_ID
        banner_id = (cfg.admob_banner_id or "").strip() or DEFAULT_TEST_ADMOB_BANNER_ID
        interstitial_id = (cfg.admob_interstitial_id or "").strip() or DEFAULT_TEST_ADMOB_INTERSTITIAL_ID
        return {
            "ads_enabled": ads_enabled,
            "admob_app_id": app_id,
            "admob_banner_id": banner_id,
            "admob_interstitial_id": interstitial_id,
            "web_adsense_client_id": (cfg.web_adsense_client_id or "").strip(),
            "web_adsense_slot_id": (cfg.web_adsense_slot_id or "").strip(),
            "custom_sponsor_enabled": bool(cfg.custom_sponsor_enabled),
            "custom_sponsor_title": (cfg.custom_sponsor_title or "").strip(),
            "custom_sponsor_image_url": (cfg.custom_sponsor_image_url or "").strip(),
            "custom_sponsor_click_url": (cfg.custom_sponsor_click_url or "").strip(),
            "interstitial_search_interval": 3,
            "show_ad_before_voucher": True,
            "show_ad_before_share": bool(cfg.show_ad_before_share),
        }
    finally:
        db.close()


@app.get("/api/config")
def get_app_config():
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        stores = db.query(MarketplaceStore).filter(MarketplaceStore.is_active == True).all()
        return {
            "app_name": "JhatpatCompare",
            "ads_enabled": True if cfg.ads_enabled is None else bool(cfg.ads_enabled),
            "admob_app_id": (cfg.admob_app_id or "").strip() or DEFAULT_TEST_ADMOB_APP_ID,
            "admob_banner_id": (cfg.admob_banner_id or "").strip() or DEFAULT_TEST_ADMOB_BANNER_ID,
            "admob_interstitial_id": (cfg.admob_interstitial_id or "").strip() or DEFAULT_TEST_ADMOB_INTERSTITIAL_ID,
            "show_ad_before_share": cfg.show_ad_before_share,
            "reward_per_ad_share": cfg.reward_per_ad_share,
            "referral_bonus": cfg.referral_bonus,
            "min_withdrawal_amount": cfg.min_withdrawal_amount,
            "require_referred_friend_order": cfg.require_referred_friend_order,
            "min_referred_orders": cfg.min_referred_orders,
            "razorpay_enabled": cfg.razorpay_enabled and bool(cfg.razorpay_key_id),
            "razorpay_key_id": cfg.razorpay_key_id if cfg.razorpay_enabled else "",
            "active_stores": [s.name for s in stores],
            "terms": [
                f"Earn ₹{cfg.reward_per_ad_share:.0f} every time you watch a short ad and share your referral link.",
                f"Withdraw directly to your UPI ID once your wallet reaches ₹{cfg.min_withdrawal_amount:.0f}.",
                (
                    f"At least {cfg.min_referred_orders} referred friend order is required to unlock UPI payouts."
                    if cfg.require_referred_friend_order
                    else "No minimum friend order requirement — withdraw immediately at threshold."
                ),
            ],
        }
    finally:
        db.close()


@app.get("/api/trending-feed")
async def get_trending_feed(
    pincode: str = "482001",
    slot: str = "auto",
):
    clean_pin = pincode.strip() if PINCODE_PATTERN.match(pincode.strip()) else "482001"
    detected_slot, ist_time = get_ist_time_context()
    clean_slot = slot.strip().lower()
    active_slot = clean_slot if clean_slot in TIME_SLOTS_CONFIG else detected_slot
    slot_cfg = TIME_SLOTS_CONFIG[active_slot]

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        stores = db.query(MarketplaceStore).filter(MarketplaceStore.is_active == True).order_by(MarketplaceStore.id.asc()).all()

        async def build_item(chip: dict[str, str]) -> dict[str, Any]:
            q_low = chip["query"].lower()
            matched = find_best_catalog_match(q_low)
            img_url = await resolve_dynamic_product_image(
                matched["image_query"] if matched else chip["query"],
                matched["category"] if matched else chip["category"],
            )
            cheapest_platform = "Blinkit"
            cheapest_price = 0.0
            cheapest_mrp = 0.0
            cheapest_eta = "10 mins"
            cheapest_color = "#059669"
            stores_count = 0

            for store in stores:
                if matched and store.name not in matched["rates"]:
                    continue
                base_rate = matched["rates"][store.name] if matched else 59.0
                mrp, selling = apply_price_markup(base_rate, cfg, store.store_markup)
                stores_count += 1
                if cheapest_price == 0.0 or selling < cheapest_price:
                    cheapest_price = selling
                    cheapest_mrp = mrp
                    cheapest_platform = store.name
                    cheapest_eta = store.eta_label
                    cheapest_color = store.brand_color

            if stores_count == 0:
                fallback_base = min(matched["rates"].values()) if matched else 59.0
                cheapest_mrp, cheapest_price = apply_price_markup(fallback_base, cfg, 0.0)
                stores_count = 1

            return {
                "label": chip["label"],
                "query": chip["query"],
                "product_name": matched["title"] if matched else chip["query"],
                "category": matched["category"] if matched else chip["category"],
                "image_url": img_url,
                "cheapest_platform": cheapest_platform,
                "cheapest_price": cheapest_price,
                "mrp": cheapest_mrp,
                "savings": round(max(0.0, cheapest_mrp - cheapest_price), 2),
                "delivery_time": cheapest_eta,
                "brand_color": cheapest_color,
                "stores_count": stores_count,
            }

        items = await asyncio.gather(*(build_item(c) for c in slot_cfg["chips"]))
        return {
            "slot": active_slot,
            "detected_slot": detected_slot,
            "label": slot_cfg["label"],
            "headline": slot_cfg["headline"].replace("{pincode}", clean_pin),
            "subheadline": slot_cfg["subheadline"],
            "ist_time": ist_time,
            "pincode": clean_pin,
            "default_query": slot_cfg["default_query"],
            "chips": slot_cfg["chips"],
            "items": list(items),
        }
    finally:
        db.close()


@app.get("/api/compare")
@app.get("/api/search")
async def compare_products(
    q: str = "",
    pincode: str = "482001",
    category: str = "all",
):
    current_slot, _ = get_ist_time_context()
    clean_q = q.strip()[:120] or TIME_SLOTS_CONFIG[current_slot]["default_query"]
    clean_pin = pincode.strip() if PINCODE_PATTERN.match(pincode.strip()) else "482001"
    clean_cat = category.strip().lower() if category.strip().lower() in ("all", "grocery", "fashion", "electronics") else "all"

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        query_stores = db.query(MarketplaceStore).filter(MarketplaceStore.is_active == True)
        if clean_cat != "all":
            query_stores = query_stores.filter(MarketplaceStore.category == clean_cat)
        stores = query_stores.order_by(MarketplaceStore.id.asc()).all()

        results: list[dict[str, Any]] = []
        unified_rapid_key = resolve_secret("RAPIDAPI_KEY", cfg.rapidapi_key_db)

        # 1. Unified RapidAPI Scrapers (Grocery / Amazon-Flipkart / Myntra-Meesho)
        if cfg.enable_rapidapi_scraper and unified_rapid_key:
            endpoints_to_query = []
            if clean_cat in ("all", "grocery") and cfg.grocery_scraper_url:
                endpoints_to_query.append(("grocery", cfg.grocery_scraper_url))
            if clean_cat in ("all", "electronics") and cfg.ecommerce_scraper_url:
                endpoints_to_query.append(("electronics", cfg.ecommerce_scraper_url))
            if clean_cat in ("all", "fashion") and cfg.fashion_scraper_url:
                endpoints_to_query.append(("fashion", cfg.fashion_scraper_url))

            seen_urls = set()
            for cat_name, url in endpoints_to_query:
                if url in seen_urls:
                    continue
                seen_urls.add(url)
                fetched = await fetch_rapidapi_items(url, unified_rapid_key, clean_q, clean_pin, cat_name, cfg)
                results.extend(fetched)

        # 2. Optional Per-Store Override API Keys / Endpoints
        for store in stores:
            store_key = resolve_secret(f"STORE_KEY_{store.name.upper().replace(' ', '_')}", store.override_api_key_db)
            if store.override_api_url and (store_key or unified_rapid_key):
                fetched = await fetch_rapidapi_items(
                    store.override_api_url,
                    store_key or unified_rapid_key,
                    clean_q,
                    clean_pin,
                    store.category,
                    cfg,
                )
                results.extend(fetched)

        # 3. Optional Custom JSON Product Feed (SSRF-validated)
        if cfg.enable_custom_json_feed and cfg.custom_json_feed_url and is_safe_public_https_url(cfg.custom_json_feed_url):
            try:
                async with httpx.AsyncClient(timeout=5.0, follow_redirects=False) as client:
                    resp = await client.get(cfg.custom_json_feed_url, headers={"Accept": "application/json"})
                    if resp.status_code == 200 and len(resp.content) <= 512_000:
                        feed_items = resp.json()
                        if isinstance(feed_items, list):
                            for item in feed_items[:80]:
                                name = str(item.get("name", ""))
                                price = float(item.get("price", 0))
                                if clean_q.lower() in name.lower() and price > 0:
                                    mrp, selling = apply_price_markup(price, cfg)
                                    raw_url = str(item.get("url", ""))
                                    raw_img = str(item.get("image_url", ""))
                                    feed_cat = str(item.get("category", "grocery"))
                                    resolved_feed_img = (
                                        raw_img
                                        if is_safe_http_url(raw_img)
                                        else await resolve_dynamic_product_image(name or clean_q, feed_cat)
                                    )
                                    results.append(
                                        {
                                            "platform": str(item.get("platform", "Partner Store"))[:60],
                                            "category": feed_cat,
                                            "product_name": name[:140],
                                            "image_url": resolved_feed_img,
                                            "mrp": mrp,
                                            "selling_price": selling,
                                            "savings": round(max(0.0, mrp - selling), 2),
                                            "affiliate_url": wrap_cuelinks_affiliate_url(raw_url, cfg),
                                            "delivery_time": str(item.get("eta", "10-15 mins"))[:30],
                                            "brand_color": "#059669",
                                            "source": "custom_feed",
                                        }
                                    )
            except Exception:
                pass

        # 4. Active Marketplace Listings + Guaranteed Cuelinks Affiliate Wrapping
        matched_seed = find_best_catalog_match(clean_q.lower())
        inferred_cat = detect_query_category(clean_q, clean_cat)
        dynamic_img_for_query = await resolve_dynamic_product_image(
            matched_seed["image_query"] if matched_seed else clean_q,
            matched_seed["category"] if matched_seed else inferred_cat,
        )

        for store in stores:
            # When category == "all", match stores relevant to inferred product type if matched_seed exists
            if clean_cat == "all" and matched_seed and store.name not in matched_seed["rates"]:
                continue

            if matched_seed and store.name in matched_seed["rates"]:
                base_rate = matched_seed["rates"][store.name]
                prod_title = matched_seed["title"]
                prod_img = dynamic_img_for_query
                prod_cat = matched_seed["category"]
            else:
                seed_hash = sum(ord(ch) for ch in f"{clean_q.lower()}:{store.name}:{clean_pin[:3]}")
                anchor_map = {
                    "Blinkit": 54.0,
                    "Zepto": 52.0,
                    "BigBasket": 55.0,
                    "Flipkart Minutes": 51.0,
                    "Amazon": 499.0,
                    "Flipkart": 479.0,
                    "Myntra": 549.0,
                    "Meesho": 349.0,
                }
                base_rate = max(10.0, anchor_map.get(store.name, 199.0) + ((seed_hash % 25) - 10))
                prod_title = f"{clean_q.title()} — {store.name} Best Match"
                prod_img = dynamic_img_for_query
                prod_cat = store.category

            mrp, selling = apply_price_markup(base_rate, cfg, store.store_markup)
            direct_store_url = build_store_search_url(store, clean_q, clean_pin)
            affiliate_url = wrap_cuelinks_affiliate_url(direct_store_url, cfg)

            results.append(
                {
                    "platform": store.name,
                    "category": prod_cat,
                    "product_name": prod_title,
                    "image_url": prod_img,
                    "mrp": mrp,
                    "selling_price": selling,
                    "savings": round(max(0.0, mrp - selling), 2),
                    "affiliate_url": affiliate_url,
                    "delivery_time": store.eta_label,
                    "brand_color": store.brand_color,
                    "source": "marketplace",
                }
            )

        results.sort(key=lambda item: item["selling_price"])
        if results:
            highest = max(r["selling_price"] for r in results)
            cheapest = results[0]
            cheapest["is_cheapest"] = True
            cheapest["cheapest_save_amount"] = round(max(cheapest["savings"], highest - cheapest["selling_price"]), 2)
            for item in results[1:]:
                item["is_cheapest"] = False
                item["cheapest_save_amount"] = item["savings"]

        return {
            "query": clean_q,
            "pincode": clean_pin,
            "category": inferred_cat if clean_cat == "all" else clean_cat,
            "cuelinks_wrapped": bool(os.getenv("CUELINKS_PUB_ID", "").strip() or cfg.cuelinks_pub_id),
            "results": results,
        }
    finally:
        db.close()


# ---------------------------------------------------------------------------
# Cheapest-First Voucher Store + Razorpay Verification
# ---------------------------------------------------------------------------
@app.get("/api/vouchers")
def list_vouchers():
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        enabled_providers = {"manual"}
        if cfg.woohoo_enabled:
            enabled_providers.add("woohoo")
        if cfg.xoxoday_enabled:
            enabled_providers.add("xoxoday")
        if cfg.gyftr_enabled:
            enabled_providers.add("gyftr")

        raw_vouchers = db.query(Voucher).filter(Voucher.is_sold == False).all()
        computed = []
        for v in raw_vouchers:
            if v.provider not in enabled_providers and v.provider != "manual":
                # Keep seeded demo vouchers visible if no external provider enabled yet
                if cfg.woohoo_enabled or cfg.xoxoday_enabled or cfg.gyftr_enabled:
                    continue
            dynamic_sell = (
                compute_voucher_selling_price(v.provider_cost, v.actual_value, cfg)
                if v.provider != "manual"
                else v.selling_price
            )
            computed.append(
                {
                    "id": v.id,
                    "brand": v.brand,
                    "title": v.title,
                    "provider": v.provider,
                    "actual_value": v.actual_value,
                    "selling_price": dynamic_sell,
                    "savings": round(max(0.0, v.actual_value - dynamic_sell), 2),
                }
            )

        # Cheapest Voucher Auto-Routing Engine: keep cheapest provider per (brand, actual_value)
        if cfg.cheapest_voucher_routing:
            best_by_key: dict[tuple[str, float], dict[str, Any]] = {}
            for item in computed:
                key = (item["brand"].lower(), float(item["actual_value"]))
                if key not in best_by_key or item["selling_price"] < best_by_key[key]["selling_price"]:
                    best_by_key[key] = item
            computed = list(best_by_key.values())

        computed.sort(key=lambda item: item["selling_price"])
        return {
            "razorpay_enabled": cfg.razorpay_enabled and bool(cfg.razorpay_key_id),
            "razorpay_key_id": cfg.razorpay_key_id if cfg.razorpay_enabled else "",
            "cheapest_routing_enabled": cfg.cheapest_voucher_routing,
            "vouchers": computed,
        }
    finally:
        db.close()


@app.post("/api/vouchers/create-order/{voucher_id}")
async def create_voucher_razorpay_order(voucher_id: int):
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        v = db.query(Voucher).filter(Voucher.id == voucher_id, Voucher.is_sold == False).first()
        if not v:
            raise HTTPException(status_code=404, detail="Voucher is out of stock.")

        final_price = (
            compute_voucher_selling_price(v.provider_cost, v.actual_value, cfg)
            if v.provider != "manual"
            else v.selling_price
        )
        rzp_secret = resolve_secret("RAZORPAY_KEY_SECRET", cfg.razorpay_key_secret_db)
        if not (cfg.razorpay_enabled and cfg.razorpay_key_id and rzp_secret):
            return {
                "mode": "instant",
                "voucher_id": v.id,
                "amount": final_price,
                "brand": v.brand,
                "title": v.title,
            }

        amount_paise = int(round(final_price * 100))
        async with httpx.AsyncClient(timeout=10.0) as client:
            resp = await client.post(
                "https://api.razorpay.com/v1/orders",
                auth=(cfg.razorpay_key_id.strip(), rzp_secret),
                json={
                    "amount": amount_paise,
                    "currency": "INR",
                    "receipt": f"jhatpat_v_{v.id}_{secrets.token_hex(4)}",
                    "notes": {"brand": v.brand, "voucher_id": str(v.id)},
                },
            )
            if resp.status_code not in (200, 201):
                raise HTTPException(status_code=502, detail="Unable to create Razorpay order.")
            order_data = resp.json()

        return {
            "mode": "razorpay",
            "key_id": cfg.razorpay_key_id.strip(),
            "order_id": order_data["id"],
            "amount_paise": amount_paise,
            "amount": final_price,
            "currency": "INR",
            "brand": v.brand,
            "title": v.title,
        }
    finally:
        db.close()


@app.post("/api/vouchers/verify-and-unlock/{voucher_id}")
@app.post("/api/vouchers/buy/{voucher_id}")
def verify_and_unlock_voucher(
    voucher_id: int,
    razorpay_order_id: Optional[str] = Form(None),
    razorpay_payment_id: Optional[str] = Form(None),
    razorpay_signature: Optional[str] = Form(None),
):
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        rzp_secret = resolve_secret("RAZORPAY_KEY_SECRET", cfg.razorpay_key_secret_db)

        if cfg.razorpay_enabled and cfg.razorpay_key_id and rzp_secret:
            if not (razorpay_order_id and razorpay_payment_id and razorpay_signature):
                raise HTTPException(status_code=400, detail="Missing Razorpay payment signature.")
            signed_payload = f"{razorpay_order_id}|{razorpay_payment_id}".encode("utf-8")
            expected_sig = hmac.new(rzp_secret.encode("utf-8"), signed_payload, hashlib.sha256).hexdigest()
            if not hmac.compare_digest(expected_sig, razorpay_signature):
                raise HTTPException(status_code=400, detail="Invalid Razorpay payment signature.")

        v = db.query(Voucher).filter(Voucher.id == voucher_id, Voucher.is_sold == False).first()
        if not v:
            raise HTTPException(status_code=404, detail="Voucher already claimed or out of stock.")

        v.is_sold = True
        code = v.coupon_code
        db.commit()
        return {
            "status": "success",
            "brand": v.brand,
            "title": v.title,
            "coupon_code": code,
            "message": "Payment verified & voucher unlocked!",
        }
    finally:
        db.close()


# ---------------------------------------------------------------------------
# Zero-Login Auto-Wallet, Ad-Share Reward & UPI Withdrawals
# ---------------------------------------------------------------------------
@app.post("/api/wallet/register")
def register_wallet(device_id: str = Form(...), apply_ref_code: Optional[str] = Form(None)):
    clean_device = device_id.strip()
    if not DEVICE_ID_PATTERN.match(clean_device):
        raise HTTPException(status_code=400, detail="Invalid device_id.")

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        user = db.query(UserWallet).filter(UserWallet.device_id == clean_device).first()
        referral_message = None
        referral_error = None

        if not user:
            my_code = "JHP" + clean_device[-5:].upper()
            if db.query(UserWallet).filter(UserWallet.referral_code == my_code).first():
                my_code = "JHP" + secrets.token_hex(3).upper()
            user = UserWallet(device_id=clean_device, referral_code=my_code)
            db.add(user)
            db.flush()

        if apply_ref_code and apply_ref_code.strip():
            code_upper = apply_ref_code.strip().upper()
            if user.referred_by:
                referral_error = f"Referral code {user.referred_by} is already applied."
            elif code_upper == user.referral_code:
                referral_error = "You cannot apply your own referral code."
            else:
                referrer = db.query(UserWallet).filter(UserWallet.referral_code == code_upper).first()
                if not referrer:
                    referral_error = "Referral code not found."
                else:
                    user.referred_by = referrer.referral_code
                    referrer.balance = round(referrer.balance + cfg.referral_bonus, 2)
                    referrer.referral_count += 1
                    referral_message = f"Applied {referrer.referral_code}! ₹{cfg.referral_bonus:.0f} credited to your friend."

        db.commit()
        db.refresh(user)

        withdrawals = (
            db.query(WithdrawalRequest)
            .filter(WithdrawalRequest.device_id == clean_device)
            .order_by(WithdrawalRequest.id.desc())
            .all()
        )
        can_withdraw = user.balance >= cfg.min_withdrawal_amount and (
            (not cfg.require_referred_friend_order) or user.referred_orders_count >= cfg.min_referred_orders
        )

        return {
            "device_id": user.device_id,
            "referral_code": user.referral_code,
            "referred_by": user.referred_by,
            "balance": user.balance,
            "ad_share_count": user.ad_share_count,
            "referral_count": user.referral_count,
            "referred_orders_count": user.referred_orders_count,
            "reward_per_ad_share": cfg.reward_per_ad_share,
            "min_withdrawal_amount": cfg.min_withdrawal_amount,
            "require_referred_friend_order": cfg.require_referred_friend_order,
            "min_referred_orders": cfg.min_referred_orders,
            "can_withdraw": can_withdraw,
            "referral_message": referral_message,
            "referral_error": referral_error,
            "withdrawals": [
                {
                    "id": w.id,
                    "upi_id": w.upi_id,
                    "amount": w.amount,
                    "status": w.status,
                    "created_at": w.created_at.isoformat(),
                }
                for w in withdrawals
            ],
        }
    finally:
        db.close()


@app.post("/api/wallet/ad-share-reward")
def credit_ad_share_reward(device_id: str = Form(...)):
    clean_device = device_id.strip()
    if not DEVICE_ID_PATTERN.match(clean_device):
        raise HTTPException(status_code=400, detail="Invalid device_id.")

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        user = db.query(UserWallet).filter(UserWallet.device_id == clean_device).first()
        if not user:
            raise HTTPException(status_code=404, detail="Wallet not initialized.")

        now = datetime.utcnow()
        if user.last_ad_reward_at and (now - user.last_ad_reward_at) < timedelta(seconds=AD_REWARD_COOLDOWN_SECONDS):
            return {
                "status": "cooldown",
                "credited": 0.0,
                "balance": user.balance,
                "message": "Please wait a few seconds before claiming another ad-share reward.",
            }

        user.balance = round(user.balance + cfg.reward_per_ad_share, 2)
        user.ad_share_count += 1
        user.last_ad_reward_at = now
        db.commit()
        return {
            "status": "credited",
            "credited": cfg.reward_per_ad_share,
            "balance": user.balance,
            "ad_share_count": user.ad_share_count,
            "message": f"₹{cfg.reward_per_ad_share:.0f} credited to your wallet!",
        }
    finally:
        db.close()


@app.post("/api/wallet/withdraw")
def request_withdrawal(device_id: str = Form(...), upi_id: str = Form(...)):
    clean_device = device_id.strip()
    clean_upi = upi_id.strip()
    if not DEVICE_ID_PATTERN.match(clean_device):
        raise HTTPException(status_code=400, detail="Invalid device_id.")
    if not UPI_PATTERN.match(clean_upi):
        raise HTTPException(status_code=400, detail="Please enter a valid UPI ID (e.g. yourname@okaxis).")

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        user = db.query(UserWallet).filter(UserWallet.device_id == clean_device).first()
        if not user or user.balance < cfg.min_withdrawal_amount:
            raise HTTPException(
                status_code=400,
                detail=f"Minimum ₹{cfg.min_withdrawal_amount:.0f} balance required to withdraw.",
            )
        if cfg.require_referred_friend_order and user.referred_orders_count < cfg.min_referred_orders:
            raise HTTPException(
                status_code=400,
                detail=f"At least {cfg.min_referred_orders} verified referred friend order is required to unlock UPI payout.",
            )

        payout = round(user.balance, 2)
        user.balance = 0.0
        db.add(WithdrawalRequest(device_id=clean_device, upi_id=clean_upi, amount=payout, status="Pending"))
        db.commit()
        return {
            "status": "success",
            "amount": payout,
            "message": f"UPI withdrawal request for ₹{payout:.2f} submitted for Admin approval.",
        }
    finally:
        db.close()


# ---------------------------------------------------------------------------
# Password-Protected Master Web Admin Dashboard (/admin)
# ---------------------------------------------------------------------------
@app.get("/admin", response_class=HTMLResponse)
def admin_dashboard(_admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        stores = db.query(MarketplaceStore).order_by(MarketplaceStore.id.asc()).all()
        vouchers = db.query(Voucher).order_by(Voucher.id.desc()).all()
        users = db.query(UserWallet).order_by(UserWallet.balance.desc(), UserWallet.id.desc()).limit(50).all()
        withdrawals = db.query(WithdrawalRequest).order_by(WithdrawalRequest.id.desc()).all()

        def key_status(env_name: str, db_val: str) -> str:
            if os.getenv(env_name, "").strip():
                return "Configured via Railway Env"
            return "Saved in DB" if (db_val or "").strip() else "Not configured"

        store_rows = "".join(
            f"""
            <tr>
              <td><strong>{html.escape(s.name)}</strong><div class="sub">{html.escape(s.category)}</div></td>
              <td><input type="url" name="url_{s.id}" value="{html.escape(s.base_search_url)}" /></td>
              <td><input type="url" name="ovurl_{s.id}" value="{html.escape(s.override_api_url or '')}" placeholder="Optional store scraper URL" /></td>
              <td><input type="password" name="ovkey_{s.id}" placeholder="{'Saved (leave blank)' if s.override_api_key_db else 'Optional override key'}" /></td>
              <td><input type="number" step="0.5" name="mk_{s.id}" value="{s.store_markup}" style="width:76px" /></td>
              <td><input type="text" name="eta_{s.id}" value="{html.escape(s.eta_label)}" style="width:86px" /></td>
              <td style="text-align:center"><input type="checkbox" name="act_{s.id}" {'checked' if s.is_active else ''} /></td>
            </tr>
            """
            for s in stores
        )

        voucher_rows = "".join(
            f"""
            <tr>
              <td><strong>{html.escape(v.brand)}</strong></td>
              <td>{html.escape(v.title)}</td>
              <td>{html.escape(v.provider)}</td>
              <td class="mono">₹{v.actual_value:.0f}</td>
              <td class="mono">₹{v.provider_cost:.0f}</td>
              <td class="mono"><strong>₹{v.selling_price:.0f}</strong></td>
              <td><code>{html.escape(v.coupon_code)}</code></td>
              <td><span class="st {'sold' if v.is_sold else 'ok'}">{'SOLD' if v.is_sold else 'AVAILABLE'}</span></td>
            </tr>
            """
            for v in vouchers
        )

        user_rows = "".join(
            f"""
            <tr>
              <td class="mono">{html.escape(u.device_id)}</td>
              <td class="mono"><strong>{html.escape(u.referral_code)}</strong></td>
              <td class="mono">₹{u.balance:.2f}</td>
              <td class="mono">{u.ad_share_count}</td>
              <td class="mono">{u.referral_count}</td>
              <td class="mono"><strong>{u.referred_orders_count}</strong></td>
              <td>
                <form method="post" action="/admin/users/{u.id}/verify-order" style="display:inline">
                  <button type="submit" class="btn-sm">+1 Verify Referred Order</button>
                </form>
              </td>
            </tr>
            """
            for u in users
        ) or '<tr><td colspan="7" class="empty">No user wallets registered yet.</td></tr>'

        withdrawal_rows = "".join(
            f"""
            <tr>
              <td class="mono">#{w.id}</td>
              <td class="mono">{html.escape(w.device_id)}</td>
              <td class="mono">{html.escape(w.upi_id)}</td>
              <td class="mono"><strong>₹{w.amount:.2f}</strong></td>
              <td><span class="st {html.escape(w.status.lower())}">{html.escape(w.status)}</span></td>
              <td>
                <form method="post" action="/admin/withdraw/{w.id}" style="display:inline">
                  <input type="hidden" name="status" value="Approved" />
                  <button type="submit" class="btn-sm">Approve</button>
                </form>
                <form method="post" action="/admin/withdraw/{w.id}" style="display:inline;margin-left:6px">
                  <input type="hidden" name="status" value="Rejected" />
                  <button type="submit" class="btn-sm btn-red">Reject &amp; Refund</button>
                </form>
              </td>
            </tr>
            """
            for w in withdrawals
        ) or '<tr><td colspan="6" class="empty">No UPI withdrawal requests submitted yet.</td></tr>'

        return f"""<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>JhatpatCompare Master Admin Panel</title>
  <style>
    * {{ box-sizing: border-box; }}
    body {{ margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; background: #f8fafc; color: #0f172a; }}
    .wrap {{ max-width: 1260px; margin: 0 auto; padding: 28px 20px 64px; }}
    header {{ display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: 12px; border-bottom: 1px solid #e2e8f0; padding-bottom: 16px; margin-bottom: 24px; }}
    h1 {{ margin: 0; font-size: 24px; }}
    h2 {{ margin: 0 0 14px; font-size: 17px; color: #065f46; }}
    .sub {{ font-size: 12px; color: #64748b; }}
    .card {{ background: #fff; border: 1px solid #e2e8f0; border-radius: 14px; padding: 22px; margin-bottom: 22px; overflow-x: auto; }}
    .grid {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 14px; }}
    label {{ display: block; font-size: 12px; font-weight: 600; color: #334155; margin-bottom: 4px; }}
    input[type=text], input[type=number], input[type=url], input[type=password], select {{ width: 100%; padding: 9px 10px; border: 1px solid #cbd5e1; border-radius: 8px; font-size: 13px; background: #f8fafc; }}
    .checks {{ display: flex; flex-wrap: wrap; gap: 18px; margin: 14px 0; }}
    .checks label {{ display: inline-flex; align-items: center; gap: 6px; margin: 0; font-weight: 500; cursor: pointer; }}
    button {{ background: #059669; color: #fff; border: none; padding: 10px 18px; border-radius: 9px; font-weight: 600; font-size: 13px; cursor: pointer; }}
    button:hover {{ background: #047857; }}
    .btn-sm {{ padding: 6px 10px; font-size: 12px; border-radius: 6px; }}
    .btn-red {{ background: #dc2626; }}
    table {{ width: 100%; border-collapse: collapse; margin-top: 12px; font-size: 13px; }}
    th, td {{ border-bottom: 1px solid #e2e8f0; padding: 9px 8px; text-align: left; }}
    th {{ background: #f1f5f9; font-size: 12px; color: #475569; }}
    .mono {{ font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-variant-numeric: tabular-nums; }}
    .st {{ font-weight: 700; font-size: 12px; }}
    .st.ok, .st.approved {{ color: #059669; }}
    .st.pending {{ color: #d97706; }}
    .st.sold, .st.rejected {{ color: #dc2626; }}
    .empty {{ text-align: center; color: #64748b; padding: 18px; }}
  </style>
</head>
<body>
  <div class="wrap">
    <header>
      <div>
        <h1>JhatpatCompare — Master Admin Dashboard</h1>
        <div class="sub">8 Marketplaces (Grocery + Fashion + Electronics) · Cuelinks Commission · Razorpay · Multi-Provider Vouchers · AdMob &amp; UPI Payouts</div>
      </div>
      <div class="sub">Repo: <strong>akashtyagi534-tech/JhatpatCompare-APK</strong></div>
    </header>

    <div class="card">
      <h2>1. Marketplace Scrapers, Cuelinks Commission &amp; Dynamic Markup</h2>
      <form method="post" action="/admin/save-marketplace-settings">
        <div class="grid">
          <div>
            <label>Unified RAPIDAPI_KEY ({html.escape(key_status('RAPIDAPI_KEY', cfg.rapidapi_key_db))})</label>
            <input type="password" name="rapidapi_key" placeholder="Leave blank to keep existing key" />
          </div>
          <div>
            <label>CUELINKS_PUB_ID (Affiliate Redirector)</label>
            <input type="text" name="cuelinks_pub_id" value="{html.escape(cfg.cuelinks_pub_id or '')}" placeholder="e.g. 123456" />
          </div>
          <div>
            <label>CUELINKS_API_KEY ({html.escape(key_status('CUELINKS_API_KEY', cfg.cuelinks_api_key_db))})</label>
            <input type="password" name="cuelinks_api_key" placeholder="Leave blank to keep existing key" />
          </div>
          <div>
            <label>Grocery Scraper Endpoint (HTTPS)</label>
            <input type="url" name="grocery_scraper_url" value="{html.escape(cfg.grocery_scraper_url or '')}" />
          </div>
          <div>
            <label>Amazon / Flipkart Scraper Endpoint (HTTPS)</label>
            <input type="url" name="ecommerce_scraper_url" value="{html.escape(cfg.ecommerce_scraper_url or '')}" />
          </div>
          <div>
            <label>Myntra / Meesho Scraper Endpoint (HTTPS)</label>
            <input type="url" name="fashion_scraper_url" value="{html.escape(cfg.fashion_scraper_url or '')}" />
          </div>
          <div>
            <label>Custom JSON Feed URL (Optional HTTPS)</label>
            <input type="url" name="custom_json_feed_url" value="{html.escape(cfg.custom_json_feed_url or '')}" />
          </div>
          <div>
            <label>Markup Type</label>
            <select name="markup_type">
              <option value="flat" {'selected' if cfg.markup_type == 'flat' else ''}>Flat (₹ Add)</option>
              <option value="percent" {'selected' if cfg.markup_type == 'percent' else ''}>Percentage (% Add)</option>
            </select>
          </div>
          <div>
            <label>Dynamic Markup Value (0 = Live Rate)</label>
            <input type="number" step="0.1" name="markup_value" value="{cfg.markup_value}" />
          </div>
          <div>
            <label>Extra MRP Display Buffer (₹)</label>
            <input type="number" step="0.1" name="fake_mrp_extra" value="{cfg.fake_mrp_extra}" />
          </div>
        </div>
        <div class="checks">
          <label><input type="checkbox" name="enable_rapidapi_scraper" {'checked' if cfg.enable_rapidapi_scraper else ''} /> Enable Unified RapidAPI Scraper</label>
          <label><input type="checkbox" name="enable_custom_json_feed" {'checked' if cfg.enable_custom_json_feed else ''} /> Enable Custom JSON Feed</label>
        </div>
        <button type="submit">Save Marketplace &amp; Affiliate Settings</button>
      </form>

      <form method="post" action="/admin/save-stores" style="margin-top:20px">
        <table>
          <thead>
            <tr><th>Store</th><th>Base Search URL</th><th>Override Scraper URL</th><th>Override API Key</th><th>Markup ₹</th><th>ETA</th><th>Active</th></tr>
          </thead>
          <tbody>{store_rows}</tbody>
        </table>
        <div style="margin-top:12px"><button type="submit">Save 8 Store Controls</button></div>
      </form>
    </div>

    <div class="card">
      <h2>2. Instant Razorpay Payment &amp; Multi-Provider Voucher Engine</h2>
      <form method="post" action="/admin/save-payment-voucher-settings">
        <div class="grid">
          <div>
            <label>RAZORPAY_KEY_ID</label>
            <input type="text" name="razorpay_key_id" value="{html.escape(cfg.razorpay_key_id or '')}" placeholder="rzp_live_..." />
          </div>
          <div>
            <label>RAZORPAY_KEY_SECRET ({html.escape(key_status('RAZORPAY_KEY_SECRET', cfg.razorpay_key_secret_db))})</label>
            <input type="password" name="razorpay_key_secret" placeholder="Leave blank to keep existing secret" />
          </div>
          <div>
            <label>Voucher Commission Type</label>
            <select name="voucher_commission_type">
              <option value="fixed_inr" {'selected' if cfg.voucher_commission_type == 'fixed_inr' else ''}>Fixed INR (₹)</option>
              <option value="percentage" {'selected' if cfg.voucher_commission_type == 'percentage' else ''}>Percentage (%)</option>
            </select>
          </div>
          <div>
            <label>Voucher Commission Value</label>
            <input type="number" step="0.1" name="voucher_commission_value" value="{cfg.voucher_commission_value}" />
          </div>
          <div>
            <label>Woohoo / Qwikcilver Endpoint</label>
            <input type="url" name="woohoo_base_url" value="{html.escape(cfg.woohoo_base_url or '')}" />
          </div>
          <div>
            <label>Woohoo API Key ({html.escape(key_status('WOOHOO_API_KEY', cfg.woohoo_api_key_db))})</label>
            <input type="password" name="woohoo_api_key" placeholder="Add when ready" />
          </div>
          <div>
            <label>Xoxoday Plum Endpoint</label>
            <input type="url" name="xoxoday_base_url" value="{html.escape(cfg.xoxoday_base_url or '')}" />
          </div>
          <div>
            <label>Xoxoday API Key ({html.escape(key_status('XOXODAY_API_KEY', cfg.xoxoday_api_key_db))})</label>
            <input type="password" name="xoxoday_api_key" placeholder="Add when ready" />
          </div>
          <div>
            <label>GyFTR Endpoint</label>
            <input type="url" name="gyftr_base_url" value="{html.escape(cfg.gyftr_base_url or '')}" />
          </div>
          <div>
            <label>GyFTR API Key ({html.escape(key_status('GYFTR_API_KEY', cfg.gyftr_api_key_db))})</label>
            <input type="password" name="gyftr_api_key" placeholder="Add when ready" />
          </div>
        </div>
        <div class="checks">
          <label><input type="checkbox" name="razorpay_enabled" {'checked' if cfg.razorpay_enabled else ''} /> Enable Razorpay Checkout</label>
          <label><input type="checkbox" name="woohoo_enabled" {'checked' if cfg.woohoo_enabled else ''} /> Enable Woohoo / Qwikcilver</label>
          <label><input type="checkbox" name="xoxoday_enabled" {'checked' if cfg.xoxoday_enabled else ''} /> Enable Xoxoday Plum</label>
          <label><input type="checkbox" name="gyftr_enabled" {'checked' if cfg.gyftr_enabled else ''} /> Enable GyFTR</label>
          <label><input type="checkbox" name="cheapest_voucher_routing" {'checked' if cfg.cheapest_voucher_routing else ''} /> Enable Cheapest Voucher Auto-Routing</label>
        </div>
        <button type="submit">Save Razorpay &amp; Voucher Engine</button>
      </form>

      <form method="post" action="/admin/add-voucher" class="grid" style="margin-top:20px;align-items:end">
        <div><label>Brand</label><input type="text" name="brand" placeholder="Blinkit / Amazon" required /></div>
        <div><label>Title</label><input type="text" name="title" placeholder="₹500 Gift Card" required /></div>
        <div><label>Provider</label><select name="provider"><option value="manual">Manual</option><option value="woohoo">Woohoo</option><option value="xoxoday">Xoxoday</option><option value="gyftr">GyFTR</option></select></div>
        <div><label>Face Value ₹</label><input type="number" name="actual_value" required /></div>
        <div><label>Your Cost ₹</label><input type="number" name="provider_cost" required /></div>
        <div><label>Selling Price ₹</label><input type="number" name="selling_price" required /></div>
        <div><label>Secret Code</label><input type="text" name="coupon_code" required /></div>
        <div><button type="submit">+ Add Voucher</button></div>
      </form>

      <table>
        <thead><tr><th>Brand</th><th>Title</th><th>Provider</th><th>MRP</th><th>Cost</th><th>Selling</th><th>Secret Code</th><th>Status</th></tr></thead>
        <tbody>{voucher_rows}</tbody>
      </table>
    </div>

    <div class="card">
      <h2>3. Referral Rules, AdMob Interstitial &amp; Payout Manager</h2>
      <form method="post" action="/admin/save-referral-rules">
        <div class="grid">
          <div><label>Reward Per Ad Share (₹)</label><input type="number" step="0.5" name="reward_per_ad_share" value="{cfg.reward_per_ad_share}" /></div>
          <div><label>Friend Referral Bonus (₹)</label><input type="number" step="1" name="referral_bonus" value="{cfg.referral_bonus}" /></div>
          <div><label>Min Withdrawal Amount (₹500 / ₹1000)</label><input type="number" step="1" name="min_withdrawal_amount" value="{cfg.min_withdrawal_amount}" /></div>
          <div><label>Min Referred Friend Orders</label><input type="number" step="1" name="min_referred_orders" value="{cfg.min_referred_orders}" /></div>
          <div><label>AdMob Interstitial Ad Unit ID</label><input type="text" name="admob_interstitial_id" value="{html.escape(cfg.admob_interstitial_id or '')}" /></div>
        </div>
        <div class="checks">
          <label><input type="checkbox" name="show_ad_before_share" {'checked' if cfg.show_ad_before_share else ''} /> Play AdMob Interstitial Before Share</label>
          <label><input type="checkbox" name="require_referred_friend_order" {'checked' if cfg.require_referred_friend_order else ''} /> Require Referred Friend Order to Unlock UPI Payout</label>
        </div>
        <button type="submit">Save Referral &amp; Payout Rules</button>
      </form>

      <h3 style="margin-top:22px;font-size:15px">Verify Referred Friend Orders (Device Wallets)</h3>
      <table>
        <thead><tr><th>Device ID</th><th>Ref Code</th><th>Balance</th><th>Ad Shares</th><th>Referrals</th><th>Verified Orders</th><th>Action</th></tr></thead>
        <tbody>{user_rows}</tbody>
      </table>

      <h3 style="margin-top:22px;font-size:15px">UPI Withdrawal Requests</h3>
      <table>
        <thead><tr><th>ID</th><th>Device ID</th><th>UPI ID</th><th>Amount</th><th>Status</th><th>Action</th></tr></thead>
        <tbody>{withdrawal_rows}</tbody>
      </table>
    </div>
  </div>
</body>
</html>"""
    finally:
        db.close()


@app.post("/admin/save-marketplace-settings")
async def save_marketplace_settings(request: Request, _admin: str = Depends(verify_admin)):
    form = await request.form()
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        cfg.cuelinks_pub_id = str(form.get("cuelinks_pub_id", "")).strip()[:64]
        cfg.markup_type = "percent" if form.get("markup_type") == "percent" else "flat"
        cfg.markup_value = max(0.0, float(form.get("markup_value", 0.0)))
        cfg.fake_mrp_extra = max(0.0, float(form.get("fake_mrp_extra", 0.0)))
        cfg.enable_rapidapi_scraper = "enable_rapidapi_scraper" in form
        cfg.enable_custom_json_feed = "enable_custom_json_feed" in form

        for field_name in ("grocery_scraper_url", "ecommerce_scraper_url", "fashion_scraper_url", "custom_json_feed_url"):
            val = str(form.get(field_name, "")).strip()[:400]
            if val and not is_safe_public_https_url(val):
                raise HTTPException(status_code=400, detail=f"{field_name} must be a valid public HTTPS URL.")
            setattr(cfg, field_name, val)

        new_rapid = str(form.get("rapidapi_key", "")).strip()
        if new_rapid:
            cfg.rapidapi_key_db = new_rapid[:256]
        new_cue = str(form.get("cuelinks_api_key", "")).strip()
        if new_cue:
            cfg.cuelinks_api_key_db = new_cue[:256]

        db.commit()
        return RedirectResponse(url="/admin", status_code=303)
    finally:
        db.close()


@app.post("/admin/save-stores")
async def save_stores(request: Request, _admin: str = Depends(verify_admin)):
    form = await request.form()
    db = SessionLocal()
    try:
        for s in db.query(MarketplaceStore).all():
            new_url = str(form.get(f"url_{s.id}", s.base_search_url)).strip()
            if is_safe_http_url(new_url):
                s.base_search_url = new_url
            ov_url = str(form.get(f"ovurl_{s.id}", "")).strip()[:400]
            if not ov_url or is_safe_public_https_url(ov_url):
                s.override_api_url = ov_url
            ov_key = str(form.get(f"ovkey_{s.id}", "")).strip()
            if ov_key:
                s.override_api_key_db = ov_key[:256]
            s.store_markup = float(form.get(f"mk_{s.id}", 0.0))
            s.eta_label = str(form.get(f"eta_{s.id}", s.eta_label)).strip()[:32]
            s.is_active = f"act_{s.id}" in form
        db.commit()
        return RedirectResponse(url="/admin", status_code=303)
    finally:
        db.close()


@app.post("/admin/save-payment-voucher-settings")
async def save_payment_voucher_settings(request: Request, _admin: str = Depends(verify_admin)):
    form = await request.form()
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        cfg.razorpay_enabled = "razorpay_enabled" in form
        cfg.razorpay_key_id = str(form.get("razorpay_key_id", "")).strip()[:120]
        cfg.woohoo_enabled = "woohoo_enabled" in form
        cfg.xoxoday_enabled = "xoxoday_enabled" in form
        cfg.gyftr_enabled = "gyftr_enabled" in form
        cfg.cheapest_voucher_routing = "cheapest_voucher_routing" in form
        cfg.voucher_commission_type = (
            "percentage" if form.get("voucher_commission_type") == "percentage" else "fixed_inr"
        )
        cfg.voucher_commission_value = max(0.0, float(form.get("voucher_commission_value", 2.0)))

        for url_field in ("woohoo_base_url", "xoxoday_base_url", "gyftr_base_url"):
            val = str(form.get(url_field, "")).strip()[:300]
            if val and is_safe_public_https_url(val):
                setattr(cfg, url_field, val)

        for form_key, db_attr in (
            ("razorpay_key_secret", "razorpay_key_secret_db"),
            ("woohoo_api_key", "woohoo_api_key_db"),
            ("xoxoday_api_key", "xoxoday_api_key_db"),
            ("gyftr_api_key", "gyftr_api_key_db"),
        ):
            val = str(form.get(form_key, "")).strip()
            if val:
                setattr(cfg, db_attr, val[:256])

        db.commit()
        return RedirectResponse(url="/admin", status_code=303)
    finally:
        db.close()


@app.post("/admin/add-voucher")
def add_voucher(
    brand: str = Form(...),
    title: str = Form(...),
    provider: str = Form("manual"),
    actual_value: float = Form(...),
    provider_cost: float = Form(...),
    selling_price: float = Form(...),
    coupon_code: str = Form(...),
    _admin: str = Depends(verify_admin),
):
    db = SessionLocal()
    try:
        db.add(
            Voucher(
                brand=brand.strip()[:60],
                title=title.strip()[:120],
                provider=provider if provider in ("manual", "woohoo", "xoxoday", "gyftr") else "manual",
                actual_value=max(1.0, actual_value),
                provider_cost=max(1.0, provider_cost),
                selling_price=max(1.0, selling_price),
                coupon_code=coupon_code.strip()[:80],
            )
        )
        db.commit()
        return RedirectResponse(url="/admin", status_code=303)
    finally:
        db.close()


@app.post("/admin/save-referral-rules")
async def save_referral_rules(request: Request, _admin: str = Depends(verify_admin)):
    form = await request.form()
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        cfg.reward_per_ad_share = max(0.0, float(form.get("reward_per_ad_share", 2.0)))
        cfg.referral_bonus = max(0.0, float(form.get("referral_bonus", 10.0)))
        cfg.min_withdrawal_amount = max(1.0, float(form.get("min_withdrawal_amount", 500.0)))
        cfg.min_referred_orders = max(0, int(form.get("min_referred_orders", 1)))
        cfg.admob_interstitial_id = str(form.get("admob_interstitial_id", "")).strip()[:120]
        cfg.show_ad_before_share = "show_ad_before_share" in form
        cfg.require_referred_friend_order = "require_referred_friend_order" in form
        db.commit()
        return RedirectResponse(url="/admin", status_code=303)
    finally:
        db.close()


@app.post("/admin/users/{user_id}/verify-order")
def verify_referred_order(user_id: int, _admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        user = db.query(UserWallet).filter(UserWallet.id == user_id).first()
        if user:
            user.referred_orders_count += 1
            db.commit()
        return RedirectResponse(url="/admin", status_code=303)
    finally:
        db.close()


@app.post("/admin/withdraw/{req_id}")
def update_withdrawal(
    req_id: int,
    status_val: str = Form(..., alias="status"),
    _admin: str = Depends(verify_admin),
):
    if status_val not in ("Approved", "Rejected"):
        raise HTTPException(status_code=400, detail="Invalid withdrawal status.")
    db = SessionLocal()
    try:
        w = db.query(WithdrawalRequest).filter(WithdrawalRequest.id == req_id).first()
        if w:
            prev = w.status
            w.status = status_val
            if prev == "Pending" and status_val == "Rejected":
                user = db.query(UserWallet).filter(UserWallet.device_id == w.device_id).first()
                if user:
                    user.balance = round(user.balance + w.amount, 2)
            db.commit()
        return RedirectResponse(url="/admin", status_code=303)
    finally:
        db.close()


# ---------------------------------------------------------------------------
# Authenticated JSON Admin API (Powers In-App Flutter Admin Panel)
# ---------------------------------------------------------------------------
@app.get("/api/admin/status")
def admin_setup_status():
    env_pass = os.getenv("ADMIN_PASSWORD", "").strip()
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        has_db_pass = bool(cfg and (cfg.admin_password_hash or "").strip())
        return {
            "needs_setup": (not env_pass) and (not has_db_pass),
            "username": os.getenv("ADMIN_USERNAME", "admin"),
        }
    finally:
        db.close()


@app.post("/api/admin/login")
async def admin_api_login(request: Request):
    expected_user, env_pass, stored_hash = get_active_admin_secret()
    signing_material = env_pass or stored_hash
    if not signing_material:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Admin password is not configured yet. Set ADMIN_PASSWORD in Railway or use One-Time Setup.",
        )

    username = expected_user
    password = ""
    content_type = request.headers.get("content-type", "").lower()
    if "application/json" in content_type:
        body = await request.json()
        if isinstance(body, dict):
            if body.get("username"):
                username = str(body.get("username")).strip()
            password = str(body.get("password") or "").strip()
    else:
        form = await request.form()
        if form.get("username"):
            username = str(form.get("username")).strip()
        password = str(form.get("password") or "").strip()

    user_ok = secrets.compare_digest(username.encode("utf-8"), expected_user.encode("utf-8"))
    pass_ok = check_admin_password(password, env_pass, stored_hash)
    if not (user_ok and pass_ok):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid Admin Password.")

    token = create_admin_session_token(expected_user, signing_material)
    return {
        "status": "ok",
        "authenticated": True,
        "username": expected_user,
        "token": token,
    }


@app.post("/api/admin/setup")
def admin_first_time_setup(password: str = Form(...)):
    if os.getenv("ADMIN_PASSWORD", "").strip():
        raise HTTPException(status_code=403, detail="Admin password is already managed by Railway environment variables.")
    clean_pw = password.strip()
    if len(clean_pw) < 6 or len(clean_pw) > 128:
        raise HTTPException(status_code=400, detail="Password must be between 6 and 128 characters.")
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        if cfg.admin_password_hash and cfg.admin_password_hash.strip():
            raise HTTPException(status_code=403, detail="Admin password is already configured. Please log in.")
        cfg.admin_password_hash = hash_admin_password(clean_pw)
        db.commit()
        return {"status": "ok", "message": "Master Admin password created successfully."}
    finally:
        db.close()


@app.get("/api/admin/overview")
def admin_api_overview(_admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        stores = db.query(MarketplaceStore).order_by(MarketplaceStore.id.asc()).all()
        vouchers = db.query(Voucher).order_by(Voucher.id.desc()).all()
        users = db.query(UserWallet).order_by(UserWallet.balance.desc(), UserWallet.id.desc()).limit(50).all()
        withdrawals = db.query(WithdrawalRequest).order_by(WithdrawalRequest.id.desc()).all()

        def secret_state(env_name: str, db_val: Optional[str]) -> str:
            if os.getenv(env_name, "").strip():
                return "env"
            return "db" if (db_val or "").strip() else "none"

        return {
            "config": {
                "markup_type": cfg.markup_type,
                "markup_value": cfg.markup_value,
                "fake_mrp_extra": cfg.fake_mrp_extra,
                "enable_rapidapi_scraper": cfg.enable_rapidapi_scraper,
                "enable_custom_json_feed": cfg.enable_custom_json_feed,
                "grocery_scraper_url": cfg.grocery_scraper_url or "",
                "ecommerce_scraper_url": cfg.ecommerce_scraper_url or "",
                "fashion_scraper_url": cfg.fashion_scraper_url or "",
                "custom_json_feed_url": cfg.custom_json_feed_url or "",
                "cuelinks_pub_id": cfg.cuelinks_pub_id or "",
                "razorpay_enabled": cfg.razorpay_enabled,
                "razorpay_key_id": cfg.razorpay_key_id or "",
                "woohoo_enabled": cfg.woohoo_enabled,
                "woohoo_base_url": cfg.woohoo_base_url or "",
                "xoxoday_enabled": cfg.xoxoday_enabled,
                "xoxoday_base_url": cfg.xoxoday_base_url or "",
                "gyftr_enabled": cfg.gyftr_enabled,
                "gyftr_base_url": cfg.gyftr_base_url or "",
                "voucher_commission_type": cfg.voucher_commission_type,
                "voucher_commission_value": cfg.voucher_commission_value,
                "cheapest_voucher_routing": cfg.cheapest_voucher_routing,
                "ads_enabled": True if cfg.ads_enabled is None else bool(cfg.ads_enabled),
                "admob_app_id": cfg.admob_app_id or "",
                "admob_banner_id": cfg.admob_banner_id or "",
                "admob_interstitial_id": cfg.admob_interstitial_id or "",
                "web_adsense_client_id": cfg.web_adsense_client_id or "",
                "web_adsense_slot_id": cfg.web_adsense_slot_id or "",
                "custom_sponsor_enabled": bool(cfg.custom_sponsor_enabled),
                "custom_sponsor_title": cfg.custom_sponsor_title or "",
                "custom_sponsor_image_url": cfg.custom_sponsor_image_url or "",
                "custom_sponsor_click_url": cfg.custom_sponsor_click_url or "",
                "show_ad_before_share": cfg.show_ad_before_share,
                "reward_per_ad_share": cfg.reward_per_ad_share,
                "referral_bonus": cfg.referral_bonus,
                "min_withdrawal_amount": cfg.min_withdrawal_amount,
                "require_referred_friend_order": cfg.require_referred_friend_order,
                "min_referred_orders": cfg.min_referred_orders,
                "secrets": {
                    "rapidapi": secret_state("RAPIDAPI_KEY", cfg.rapidapi_key_db),
                    "cuelinks": secret_state("CUELINKS_API_KEY", cfg.cuelinks_api_key_db),
                    "razorpay": secret_state("RAZORPAY_KEY_SECRET", cfg.razorpay_key_secret_db),
                    "woohoo": secret_state("WOOHOO_API_KEY", cfg.woohoo_api_key_db),
                    "xoxoday": secret_state("XOXODAY_API_KEY", cfg.xoxoday_api_key_db),
                    "gyftr": secret_state("GYFTR_API_KEY", cfg.gyftr_api_key_db),
                },
            },
            "stores": [
                {
                    "id": s.id,
                    "name": s.name,
                    "category": s.category,
                    "base_search_url": s.base_search_url,
                    "override_api_url": s.override_api_url or "",
                    "has_override_key": bool((s.override_api_key_db or "").strip()),
                    "store_markup": s.store_markup,
                    "eta_label": s.eta_label,
                    "brand_color": s.brand_color,
                    "is_active": s.is_active,
                }
                for s in stores
            ],
            "vouchers": [
                {
                    "id": v.id,
                    "brand": v.brand,
                    "title": v.title,
                    "provider": v.provider,
                    "actual_value": v.actual_value,
                    "provider_cost": v.provider_cost,
                    "selling_price": v.selling_price,
                    "coupon_code": v.coupon_code,
                    "is_sold": v.is_sold,
                }
                for v in vouchers
            ],
            "users": [
                {
                    "id": u.id,
                    "device_id": u.device_id,
                    "referral_code": u.referral_code,
                    "balance": u.balance,
                    "ad_share_count": u.ad_share_count,
                    "referral_count": u.referral_count,
                    "referred_orders_count": u.referred_orders_count,
                }
                for u in users
            ],
            "withdrawals": [
                {
                    "id": w.id,
                    "device_id": w.device_id,
                    "upi_id": w.upi_id,
                    "amount": w.amount,
                    "status": w.status,
                    "created_at": w.created_at.isoformat(),
                }
                for w in withdrawals
            ],
        }
    finally:
        db.close()


@app.post("/api/admin/settings/marketplace")
async def api_save_marketplace(request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        cfg.cuelinks_pub_id = str(body.get("cuelinks_pub_id", cfg.cuelinks_pub_id or "")).strip()[:64]
        cfg.markup_type = "percent" if body.get("markup_type") == "percent" else "flat"
        cfg.markup_value = max(0.0, float(body.get("markup_value", cfg.markup_value)))
        cfg.fake_mrp_extra = max(0.0, float(body.get("fake_mrp_extra", cfg.fake_mrp_extra)))
        cfg.enable_rapidapi_scraper = bool(body.get("enable_rapidapi_scraper", cfg.enable_rapidapi_scraper))
        cfg.enable_custom_json_feed = bool(body.get("enable_custom_json_feed", cfg.enable_custom_json_feed))

        for field_name in ("grocery_scraper_url", "ecommerce_scraper_url", "fashion_scraper_url", "custom_json_feed_url"):
            if field_name in body:
                val = str(body.get(field_name) or "").strip()[:400]
                if val and not is_safe_public_https_url(val):
                    raise HTTPException(status_code=400, detail=f"{field_name} must be a valid public HTTPS URL.")
                setattr(cfg, field_name, val)

        new_rapid = str(body.get("rapidapi_key") or "").strip()
        if new_rapid:
            cfg.rapidapi_key_db = new_rapid[:256]
        new_cue = str(body.get("cuelinks_api_key") or "").strip()
        if new_cue:
            cfg.cuelinks_api_key_db = new_cue[:256]

        db.commit()
        return {"status": "ok", "message": "Marketplace & scraper settings saved."}
    finally:
        db.close()


@app.post("/api/admin/stores/{store_id}")
async def api_update_store(store_id: int, request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    db = SessionLocal()
    try:
        s = db.query(MarketplaceStore).filter(MarketplaceStore.id == store_id).first()
        if not s:
            raise HTTPException(status_code=404, detail="Store not found.")
        if "is_active" in body:
            s.is_active = bool(body["is_active"])
        if "store_markup" in body:
            s.store_markup = float(body["store_markup"])
        if "eta_label" in body:
            s.eta_label = str(body["eta_label"]).strip()[:32]
        if "base_search_url" in body:
            u = str(body["base_search_url"]).strip()
            if is_safe_http_url(u):
                s.base_search_url = u
        if "override_api_url" in body:
            ov = str(body["override_api_url"] or "").strip()[:400]
            if not ov or is_safe_public_https_url(ov):
                s.override_api_url = ov
        if body.get("override_api_key"):
            s.override_api_key_db = str(body["override_api_key"]).strip()[:256]
        db.commit()
        return {"status": "ok", "message": f"{s.name} updated."}
    finally:
        db.close()


@app.post("/api/admin/settings/payments")
async def api_save_payments(request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        cfg.razorpay_enabled = bool(body.get("razorpay_enabled", cfg.razorpay_enabled))
        cfg.razorpay_key_id = str(body.get("razorpay_key_id", cfg.razorpay_key_id or "")).strip()[:120]
        cfg.woohoo_enabled = bool(body.get("woohoo_enabled", cfg.woohoo_enabled))
        cfg.xoxoday_enabled = bool(body.get("xoxoday_enabled", cfg.xoxoday_enabled))
        cfg.gyftr_enabled = bool(body.get("gyftr_enabled", cfg.gyftr_enabled))
        cfg.cheapest_voucher_routing = bool(body.get("cheapest_voucher_routing", cfg.cheapest_voucher_routing))
        cfg.voucher_commission_type = (
            "percentage" if body.get("voucher_commission_type") == "percentage" else "fixed_inr"
        )
        cfg.voucher_commission_value = max(0.0, float(body.get("voucher_commission_value", cfg.voucher_commission_value)))

        for key_name, attr in (
            ("razorpay_key_secret", "razorpay_key_secret_db"),
            ("woohoo_api_key", "woohoo_api_key_db"),
            ("xoxoday_api_key", "xoxoday_api_key_db"),
            ("gyftr_api_key", "gyftr_api_key_db"),
        ):
            val = str(body.get(key_name) or "").strip()
            if val:
                setattr(cfg, attr, val[:256])

        db.commit()
        return {"status": "ok", "message": "Payment & voucher engine settings saved."}
    finally:
        db.close()


@app.post("/api/admin/vouchers")
async def api_add_voucher(request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    brand = str(body.get("brand") or "").strip()[:60]
    title = str(body.get("title") or "").strip()[:120]
    code = str(body.get("coupon_code") or "").strip()[:80]
    provider = str(body.get("provider") or "manual").strip().lower()
    if not (brand and title and code):
        raise HTTPException(status_code=400, detail="Brand, title, and secret code are required.")
    db = SessionLocal()
    try:
        v = Voucher(
            brand=brand,
            title=title,
            provider=provider if provider in ("manual", "woohoo", "xoxoday", "gyftr") else "manual",
            actual_value=max(1.0, float(body.get("actual_value", 100))),
            provider_cost=max(1.0, float(body.get("provider_cost", 90))),
            selling_price=max(1.0, float(body.get("selling_price", 95))),
            coupon_code=code,
        )
        db.add(v)
        db.commit()
        return {"status": "ok", "id": v.id, "message": "Voucher added to store."}
    finally:
        db.close()


@app.post("/api/admin/settings/referrals")
async def api_save_referrals(request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        cfg.reward_per_ad_share = max(0.0, float(body.get("reward_per_ad_share", cfg.reward_per_ad_share)))
        cfg.referral_bonus = max(0.0, float(body.get("referral_bonus", cfg.referral_bonus)))
        cfg.min_withdrawal_amount = max(1.0, float(body.get("min_withdrawal_amount", cfg.min_withdrawal_amount)))
        cfg.min_referred_orders = max(0, int(body.get("min_referred_orders", cfg.min_referred_orders)))
        cfg.admob_interstitial_id = str(body.get("admob_interstitial_id", cfg.admob_interstitial_id or "")).strip()[:120]
        cfg.show_ad_before_share = bool(body.get("show_ad_before_share", cfg.show_ad_before_share))
        cfg.require_referred_friend_order = bool(
            body.get("require_referred_friend_order", cfg.require_referred_friend_order)
        )
        db.commit()
        return {"status": "ok", "message": "AdMob & referral payout rules saved."}
    finally:
        db.close()


@app.post("/api/admin/settings/ads")
async def api_save_ads_settings(request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    sponsor_img = str(body.get("custom_sponsor_image_url") or "").strip()
    sponsor_click = str(body.get("custom_sponsor_click_url") or "").strip()[:500]
    if sponsor_img and not is_safe_sponsor_image_src(sponsor_img):
        raise HTTPException(status_code=400, detail="Custom sponsor banner image must be a valid HTTPS URL or PNG/JPG/WebP upload under 1MB.")
    if sponsor_click and not is_safe_http_url(sponsor_click):
        raise HTTPException(status_code=400, detail="Custom sponsor click URL must start with http:// or https://.")

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        cfg.ads_enabled = bool(body.get("ads_enabled", True))
        cfg.admob_app_id = str(body.get("admob_app_id") or "").strip()[:120]
        cfg.admob_banner_id = str(body.get("admob_banner_id") or "").strip()[:120]
        cfg.admob_interstitial_id = str(body.get("admob_interstitial_id") or "").strip()[:120]
        cfg.web_adsense_client_id = str(body.get("web_adsense_client_id") or "").strip()[:120]
        cfg.web_adsense_slot_id = str(body.get("web_adsense_slot_id") or "").strip()[:120]
        cfg.custom_sponsor_enabled = bool(body.get("custom_sponsor_enabled", False))
        cfg.custom_sponsor_title = str(body.get("custom_sponsor_title") or "").strip()[:140]
        cfg.custom_sponsor_image_url = sponsor_img
        cfg.custom_sponsor_click_url = sponsor_click
        if "show_ad_before_share" in body:
            cfg.show_ad_before_share = bool(body.get("show_ad_before_share"))
        db.commit()
        return {"status": "ok", "message": "AdMob & Web Ad settings saved live."}
    finally:
        db.close()


@app.post("/api/admin/users/{user_id}/verify-order")
def api_verify_referred_order(user_id: int, _admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        user = db.query(UserWallet).filter(UserWallet.id == user_id).first()
        if not user:
            raise HTTPException(status_code=404, detail="User wallet not found.")
        user.referred_orders_count += 1
        db.commit()
        return {"status": "ok", "referred_orders_count": user.referred_orders_count}
    finally:
        db.close()


@app.post("/api/admin/withdraw/{req_id}")
async def api_update_withdrawal(req_id: int, request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    status_val = str(body.get("status") or "").strip()
    if status_val not in ("Approved", "Rejected"):
        raise HTTPException(status_code=400, detail="Invalid withdrawal status.")
    db = SessionLocal()
    try:
        w = db.query(WithdrawalRequest).filter(WithdrawalRequest.id == req_id).first()
        if not w:
            raise HTTPException(status_code=404, detail="Withdrawal request not found.")
        prev = w.status
        w.status = status_val
        if prev == "Pending" and status_val == "Rejected":
            user = db.query(UserWallet).filter(UserWallet.device_id == w.device_id).first()
            if user:
                user.balance = round(user.balance + w.amount, 2)
        db.commit()
        return {"status": "ok", "withdrawal_status": w.status}
    finally:
        db.close()
