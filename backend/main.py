import asyncio
import base64
from collections import deque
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
from urllib.parse import quote, quote_plus, urlencode, urlparse

import json
import httpx
from fastapi import Depends, FastAPI, File, Form, HTTPException, Request, UploadFile, status
from fastapi.responses import HTMLResponse, JSONResponse, PlainTextResponse, RedirectResponse, Response
from fastapi.security import HTTPBasic, HTTPBasicCredentials
from sqlalchemy import BigInteger, Boolean, Column, DateTime, Float, Integer, String, Text, UniqueConstraint, create_engine, func, inspect, text
from sqlalchemy.orm import declarative_base, sessionmaker

APP_ADS_TXT_LINE = "google.com, pub-8854269216923512, DIRECT, f08c47fec0942fa0"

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

DEFAULT_LIVE_ADMOB_APP_ID = "ca-app-pub-8854269216923512~1132551909"
DEFAULT_LIVE_ADMOB_BANNER_ID = "ca-app-pub-8854269216923512/2521655195"
DEFAULT_LIVE_ADMOB_INTERSTITIAL_ID = "ca-app-pub-8854269216923512/2653196333"
DEFAULT_LIVE_ADMOB_APP_OPEN_ID = "ca-app-pub-8854269216923512/3451593487"

LEGACY_TEST_ADMOB_IDS = {
    "ca-app-pub-3940256099942544~3347511713",
    "ca-app-pub-3940256099942544/6300978111",
    "ca-app-pub-3940256099942544/1033173712",
    "ca-app-pub-3940256099942544/9257395921",
}


def resolve_live_admob_id(stored: Optional[str], fallback: str) -> str:
    clean = (stored or "").strip()
    if not clean or clean in LEGACY_TEST_ADMOB_IDS:
        return fallback
    return clean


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
    swiggy_scraper_url = Column(String(400), default="")
    zomato_scraper_url = Column(String(400), default="")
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
        default=DEFAULT_LIVE_ADMOB_APP_ID,
    )
    admob_banner_id = Column(
        String(120),
        default=DEFAULT_LIVE_ADMOB_BANNER_ID,
    )
    admob_interstitial_id = Column(
        String(120),
        default=DEFAULT_LIVE_ADMOB_INTERSTITIAL_ID,
    )
    admob_app_open_id = Column(
        String(120),
        default=DEFAULT_LIVE_ADMOB_APP_OPEN_ID,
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

    # Android App Version Control, Auto-Sync & Force Update Settings
    latest_app_version = Column(String(24), default="2.0.0")
    force_update = Column(Boolean, default=False)
    play_store_url = Column(
        String(400),
        default="https://play.google.com/store/apps/details?id=com.jhatpatcompare.jhatpat_compare",
    )
    apk_download_url = Column(
        String(500),
        default="https://github.com/akashtyagi534-tech/JhatpatCompare-APK/releases/latest/download/JhatpatCompare-Client-arm64.apk",
    )
    admin_apk_download_url = Column(
        String(500),
        default="https://github.com/akashtyagi534-tech/JhatpatCompare-APK/releases/latest/download/JhatpatAdmin-Panel-arm64.apk",
    )
    auto_sync_github_releases = Column(Boolean, default=True)
    last_announced_app_version = Column(String(24), default="2.0.0")
    update_message = Column(
        String(300),
        default="A new version of JhatpatCompare is available with faster live price comparisons and improved deals.",
    )

    # Write-Only Admin Key Overrides (Server Env Variables always take priority if set)
    rapidapi_key_db = Column(String(256), default="")
    cuelinks_api_key_db = Column(String(256), default="")
    amazon_associate_tag = Column(String(80), default="")
    flipkart_affiliate_id = Column(String(80), default="")
    flipkart_affiliate_token = Column(String(160), default="")
    meesho_affiliate_id = Column(String(80), default="")
    myntra_affiliate_id = Column(String(80), default="")
    jiomart_affiliate_id = Column(String(80), default="")
    earnkaro_api_key_db = Column(String(256), default="")
    firebase_sa_json_db = Column(Text, default="")
    razorpay_key_secret_db = Column(String(256), default="")
    woohoo_api_key_db = Column(String(256), default="")
    xoxoday_api_key_db = Column(String(256), default="")
    gyftr_api_key_db = Column(String(256), default="")
    admin_password_hash = Column(String(256), default="")

    # Admin-Controlled Maintenance Mode & Hosted Work Photo
    maintenance_mode = Column(Boolean, default=False)
    maintenance_image_url = Column(Text, default="")
    maintenance_image_b64 = Column(Text, default="")
    maintenance_image_mime = Column(String(48), default="image/jpeg")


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
    full_name = Column(String(80), default="")
    mobile_number = Column(String(20), index=True, default="")
    google_email = Column(String(120), index=True, default="")
    password_hash = Column(String(256), default="")
    login_method = Column(String(20), default="guest")
    preferred_store = Column(String(40), default="")
    total_searches = Column(Integer, default=0)
    balance = Column(Float, default=0.0)
    total_money_saved = Column(Float, default=0.0)
    deals_clicked_count = Column(Integer, default=0)
    last_basket_json = Column(Text, default="")
    ad_share_count = Column(Integer, default=0)
    referral_count = Column(Integer, default=0)
    referred_orders_count = Column(Integer, default=0)
    is_blocked = Column(Boolean, default=False)
    last_active_at = Column(DateTime, nullable=True)
    last_ad_reward_at = Column(DateTime, nullable=True)
    created_at = Column(DateTime, default=datetime.utcnow)


class UserSession(Base):
    __tablename__ = "user_sessions"
    token = Column(String(80), primary_key=True, index=True)
    user_id = Column(Integer, index=True, nullable=False)
    expires_at_ms = Column(BigInteger, nullable=False)
    created_at = Column(DateTime, default=datetime.utcnow)


class UserActivityLog(Base):
    __tablename__ = "user_activity_logs"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, index=True, nullable=True)
    device_id = Column(String(40), index=True, default="")
    mobile_number = Column(String(20), index=True, default="")
    event_type = Column(String(24), index=True, default="search")  # "search" or "click"
    query = Column(String(160), default="")
    matched_product = Column(String(200), default="")
    pincode = Column(String(12), default="")
    clicked_store = Column(String(48), default="")
    saved_amount = Column(Float, default=0.0)
    target_url = Column(String(500), default="")
    created_at = Column(DateTime, index=True, default=datetime.utcnow)


class AdminCmsItem(Base):
    __tablename__ = "admin_cms_items"
    id = Column(Integer, primary_key=True, index=True)
    section_type = Column(String(24), index=True, default="banner")  # "banner", "deal", "trending"
    title = Column(String(160), nullable=False)
    subtitle = Column(String(280), default="")
    badge_text = Column(String(48), default="")
    image_url = Column(Text, default="")
    action_query = Column(String(160), default="")
    action_url = Column(String(500), default="")
    store_name = Column(String(48), default="")
    offer_price = Column(Float, default=0.0)
    mrp = Column(Float, default=0.0)
    sort_order = Column(Integer, default=0)
    is_active = Column(Boolean, default=True)
    created_at = Column(DateTime, default=datetime.utcnow)


class WithdrawalRequest(Base):
    __tablename__ = "withdrawals"
    id = Column(Integer, primary_key=True, index=True)
    device_id = Column(String(40), index=True, nullable=False)
    upi_id = Column(String(100), nullable=False)
    amount = Column(Float, nullable=False)
    status = Column(String(20), default="Pending")  # Pending, Approved, Rejected
    created_at = Column(DateTime, default=datetime.utcnow)


class DealNotification(Base):
    __tablename__ = "deal_notifications"
    id = Column(Integer, primary_key=True, index=True)
    title = Column(String(140), nullable=False)
    message = Column(String(450), nullable=False)
    deep_link_query = Column(String(140), default="")
    deep_link_url = Column(String(500), default="")
    category = Column(String(30), default="all")
    created_at = Column(DateTime, default=datetime.utcnow)


class DevicePushToken(Base):
    __tablename__ = "device_push_tokens"
    id = Column(Integer, primary_key=True, index=True)
    device_id = Column(String(40), unique=True, index=True, nullable=False)
    fcm_token = Column(String(512), nullable=False)
    platform = Column(String(24), default="android")
    updated_at = Column(DateTime, default=datetime.utcnow)


class PromoCoupon(Base):
    __tablename__ = "promo_coupons"
    id = Column(Integer, primary_key=True, index=True)
    platform = Column(String(60), nullable=False)
    code = Column(String(40), unique=True, nullable=False)
    title = Column(String(160), nullable=False)
    description = Column(String(280), default="")
    min_order = Column(Integer, default=0)
    end_date = Column(String(40), default="")
    affiliate_url = Column(String(500), default="")
    brand_color = Column(String(20), default="#059669")
    is_active = Column(Boolean, default=True)
    created_at = Column(DateTime, default=datetime.utcnow)


class ScratchClaim(Base):
    __tablename__ = "scratch_claims"
    __table_args__ = (UniqueConstraint("device_id", "claim_date", name="uq_scratch_device_day"),)
    id = Column(Integer, primary_key=True, index=True)
    device_id = Column(String(40), index=True, nullable=False)
    claim_date = Column(String(16), nullable=False)
    reward_type = Column(String(20), nullable=False)
    reward_value = Column(Float, default=0.0)
    reward_title = Column(String(200), nullable=False)
    coupon_code = Column(String(40), default="")
    created_at = Column(DateTime, default=datetime.utcnow)


class CartPriceAlert(Base):
    __tablename__ = "cart_price_alerts"
    id = Column(Integer, primary_key=True, index=True)
    device_id = Column(String(40), index=True, nullable=False)
    fcm_token = Column(String(512), default="")
    pincode = Column(String(10), default="482001")
    alert_type = Column(String(20), default="cart")  # "cart" or "product"
    alert_title = Column(String(200), nullable=False)
    items_json = Column(Text, nullable=False)
    current_price = Column(Float, nullable=False)
    target_price = Column(Float, nullable=False)
    cheapest_platform = Column(String(60), default="")
    affiliate_url = Column(String(500), default="")
    is_active = Column(Boolean, default=True)
    is_triggered = Column(Boolean, default=False)
    last_checked_price = Column(Float, default=0.0)
    last_checked_at = Column(DateTime, default=datetime.utcnow)
    triggered_at = Column(DateTime, nullable=True)
    created_at = Column(DateTime, default=datetime.utcnow)


class VoucherOrder(Base):
    __tablename__ = "voucher_orders"
    order_id = Column(String(80), primary_key=True, index=True)
    voucher_id = Column(Integer, index=True, nullable=False)
    amount_paise = Column(Integer, nullable=False)
    status = Column(String(24), default="created")
    payment_id = Column(String(80), default="")
    created_at = Column(DateTime, default=datetime.utcnow)


class LiveObservedPrice(Base):
    __tablename__ = "live_observed_prices"
    __table_args__ = (UniqueConstraint("pincode", "platform", "query_key", name="uq_obs_pin_plat_q"),)
    id = Column(Integer, primary_key=True, index=True)
    pincode = Column(String(10), index=True, nullable=False)
    platform = Column(String(40), index=True, nullable=False)
    query_key = Column(String(160), index=True, nullable=False)
    product_name = Column(String(180), default="")
    pack_size = Column(String(40), default="")
    selling_price = Column(Float, nullable=False)
    mrp = Column(Float, default=0.0)
    direct_url = Column(String(500), default="")
    updated_at = Column(DateTime, default=datetime.utcnow)


class SystemErrorLog(Base):
    __tablename__ = "system_error_logs"
    id = Column(Integer, primary_key=True, index=True)
    service_key = Column(String(80), index=True, nullable=False)
    status = Column(String(20), default="error")
    error_message = Column(String(500), nullable=False)
    created_at = Column(DateTime, default=datetime.utcnow)


Base.metadata.create_all(bind=engine)


app = FastAPI(title="JhatpatCompare SuperApp API", version="2.0.0")
security = HTTPBasic(auto_error=False)


@app.middleware("http")
async def scoped_public_cors(request: Request, call_next):
    if request.method == "OPTIONS" and (request.url.path.startswith("/api/") or request.url.path == "/health"):
        return PlainTextResponse(
            "",
            status_code=204,
            headers={
                "Access-Control-Allow-Origin": "*",
                "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
                "Access-Control-Allow-Headers": "Content-Type, Authorization, Cache-Control, Pragma",
            },
        )
    response = await call_next(request)
    if request.url.path.startswith("/api/") or request.url.path == "/health":
        response.headers["Access-Control-Allow-Origin"] = "*"
        response.headers["Access-Control-Allow-Methods"] = "GET, POST, PUT, DELETE, OPTIONS"
        response.headers["Access-Control-Allow-Headers"] = "Content-Type, Authorization, Cache-Control, Pragma"
        response.headers["Cache-Control"] = "no-store, no-cache, must-revalidate, max-age=0"
        response.headers["Pragma"] = "no-cache"
    return response


def ensure_schema_migrations() -> None:
    try:
        Base.metadata.create_all(bind=engine)
    except Exception:
        pass
    try:
        cols = {c["name"] for c in inspect(engine).get_columns("app_config")}
        migrations = [
            ("admin_password_hash", "ALTER TABLE app_config ADD COLUMN admin_password_hash VARCHAR(256) DEFAULT ''"),
            ("amazon_associate_tag", "ALTER TABLE app_config ADD COLUMN amazon_associate_tag VARCHAR(80) DEFAULT ''"),
            ("flipkart_affiliate_id", "ALTER TABLE app_config ADD COLUMN flipkart_affiliate_id VARCHAR(80) DEFAULT ''"),
            ("flipkart_affiliate_token", "ALTER TABLE app_config ADD COLUMN flipkart_affiliate_token VARCHAR(160) DEFAULT ''"),
            ("meesho_affiliate_id", "ALTER TABLE app_config ADD COLUMN meesho_affiliate_id VARCHAR(80) DEFAULT ''"),
            ("myntra_affiliate_id", "ALTER TABLE app_config ADD COLUMN myntra_affiliate_id VARCHAR(80) DEFAULT ''"),
            ("jiomart_affiliate_id", "ALTER TABLE app_config ADD COLUMN jiomart_affiliate_id VARCHAR(80) DEFAULT ''"),
            ("earnkaro_api_key_db", "ALTER TABLE app_config ADD COLUMN earnkaro_api_key_db VARCHAR(256) DEFAULT ''"),
            ("ads_enabled", "ALTER TABLE app_config ADD COLUMN ads_enabled BOOLEAN DEFAULT TRUE"),
            (
                "admob_app_id",
                f"ALTER TABLE app_config ADD COLUMN admob_app_id VARCHAR(120) DEFAULT '{DEFAULT_LIVE_ADMOB_APP_ID}'",
            ),
            (
                "admob_banner_id",
                f"ALTER TABLE app_config ADD COLUMN admob_banner_id VARCHAR(120) DEFAULT '{DEFAULT_LIVE_ADMOB_BANNER_ID}'",
            ),
            (
                "admob_app_open_id",
                f"ALTER TABLE app_config ADD COLUMN admob_app_open_id VARCHAR(120) DEFAULT '{DEFAULT_LIVE_ADMOB_APP_OPEN_ID}'",
            ),
            ("swiggy_scraper_url", "ALTER TABLE app_config ADD COLUMN swiggy_scraper_url VARCHAR(400) DEFAULT ''"),
            ("zomato_scraper_url", "ALTER TABLE app_config ADD COLUMN zomato_scraper_url VARCHAR(400) DEFAULT ''"),
            ("web_adsense_client_id", "ALTER TABLE app_config ADD COLUMN web_adsense_client_id VARCHAR(120) DEFAULT ''"),
            ("web_adsense_slot_id", "ALTER TABLE app_config ADD COLUMN web_adsense_slot_id VARCHAR(120) DEFAULT ''"),
            ("custom_sponsor_enabled", "ALTER TABLE app_config ADD COLUMN custom_sponsor_enabled BOOLEAN DEFAULT FALSE"),
            ("custom_sponsor_title", "ALTER TABLE app_config ADD COLUMN custom_sponsor_title VARCHAR(140) DEFAULT ''"),
            ("custom_sponsor_image_url", "ALTER TABLE app_config ADD COLUMN custom_sponsor_image_url TEXT DEFAULT ''"),
            ("custom_sponsor_click_url", "ALTER TABLE app_config ADD COLUMN custom_sponsor_click_url VARCHAR(500) DEFAULT ''"),
            ("latest_app_version", "ALTER TABLE app_config ADD COLUMN latest_app_version VARCHAR(24) DEFAULT '2.0.0'"),
            ("force_update", "ALTER TABLE app_config ADD COLUMN force_update BOOLEAN DEFAULT FALSE"),
            (
                "play_store_url",
                "ALTER TABLE app_config ADD COLUMN play_store_url VARCHAR(400) DEFAULT 'https://play.google.com/store/apps/details?id=com.jhatpatcompare.jhatpat_compare'",
            ),
            (
                "apk_download_url",
                "ALTER TABLE app_config ADD COLUMN apk_download_url VARCHAR(500) DEFAULT 'https://github.com/akashtyagi534-tech/JhatpatCompare-APK/releases/latest/download/JhatpatCompare-Client-arm64.apk'",
            ),
            (
                "admin_apk_download_url",
                "ALTER TABLE app_config ADD COLUMN admin_apk_download_url VARCHAR(500) DEFAULT 'https://github.com/akashtyagi534-tech/JhatpatCompare-APK/releases/latest/download/JhatpatAdmin-Panel-arm64.apk'",
            ),
            ("auto_sync_github_releases", "ALTER TABLE app_config ADD COLUMN auto_sync_github_releases BOOLEAN DEFAULT TRUE"),
            ("last_announced_app_version", "ALTER TABLE app_config ADD COLUMN last_announced_app_version VARCHAR(24) DEFAULT '2.0.0'"),
            (
                "update_message",
                "ALTER TABLE app_config ADD COLUMN update_message VARCHAR(300) DEFAULT 'A new version of JhatpatCompare is available with faster live price comparisons and improved deals.'",
            ),
            ("firebase_sa_json_db", "ALTER TABLE app_config ADD COLUMN firebase_sa_json_db TEXT DEFAULT ''"),
            ("maintenance_mode", "ALTER TABLE app_config ADD COLUMN maintenance_mode BOOLEAN DEFAULT FALSE"),
            ("maintenance_image_url", "ALTER TABLE app_config ADD COLUMN maintenance_image_url TEXT DEFAULT ''"),
            ("maintenance_image_b64", "ALTER TABLE app_config ADD COLUMN maintenance_image_b64 TEXT DEFAULT ''"),
            ("maintenance_image_mime", "ALTER TABLE app_config ADD COLUMN maintenance_image_mime VARCHAR(48) DEFAULT 'image/jpeg'"),
        ]
        for col_name, ddl in migrations:
            if col_name not in cols:
                try:
                    with engine.begin() as conn:
                        conn.execute(text(ddl))
                except Exception:
                    pass
        user_cols = {c["name"] for c in inspect(engine).get_columns("users")}
        user_migrations = [
            ("total_money_saved", "ALTER TABLE users ADD COLUMN total_money_saved FLOAT DEFAULT 0.0"),
            ("deals_clicked_count", "ALTER TABLE users ADD COLUMN deals_clicked_count INTEGER DEFAULT 0"),
            ("last_basket_json", "ALTER TABLE users ADD COLUMN last_basket_json TEXT DEFAULT ''"),
            ("full_name", "ALTER TABLE users ADD COLUMN full_name VARCHAR(80) DEFAULT ''"),
            ("mobile_number", "ALTER TABLE users ADD COLUMN mobile_number VARCHAR(20) DEFAULT ''"),
            ("google_email", "ALTER TABLE users ADD COLUMN google_email VARCHAR(120) DEFAULT ''"),
            ("password_hash", "ALTER TABLE users ADD COLUMN password_hash VARCHAR(256) DEFAULT ''"),
            ("login_method", "ALTER TABLE users ADD COLUMN login_method VARCHAR(20) DEFAULT 'guest'"),
            ("preferred_store", "ALTER TABLE users ADD COLUMN preferred_store VARCHAR(40) DEFAULT ''"),
            ("total_searches", "ALTER TABLE users ADD COLUMN total_searches INTEGER DEFAULT 0"),
            ("is_blocked", "ALTER TABLE users ADD COLUMN is_blocked BOOLEAN DEFAULT FALSE"),
            ("last_active_at", "ALTER TABLE users ADD COLUMN last_active_at TIMESTAMP"),
        ]
        for col_name, ddl in user_migrations:
            if col_name not in user_cols:
                try:
                    with engine.begin() as conn:
                        conn.execute(text(ddl))
                except Exception:
                    pass
        if not DATABASE_URL.startswith("sqlite"):
            try:
                with engine.begin() as conn:
                    conn.execute(text("ALTER TABLE user_sessions ALTER COLUMN expires_at_ms TYPE BIGINT"))
            except Exception:
                pass
        coupon_cols = {c["name"] for c in inspect(engine).get_columns("promo_coupons")}
        coupon_migrations = [
            ("end_date", "ALTER TABLE promo_coupons ADD COLUMN end_date VARCHAR(40) DEFAULT ''"),
            ("affiliate_url", "ALTER TABLE promo_coupons ADD COLUMN affiliate_url VARCHAR(500) DEFAULT ''"),
        ]
        for col_name, ddl in coupon_migrations:
            if col_name not in coupon_cols:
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
        cfg = db.query(AppConfig).first()
        if not cfg:
            cfg = AppConfig()
            db.add(cfg)
            db.flush()
        else:
            # Auto-upgrade legacy Google test IDs or blanks to live production AdMob IDs
            if not (cfg.admob_app_id or "").strip() or (cfg.admob_app_id or "").strip() in LEGACY_TEST_ADMOB_IDS:
                cfg.admob_app_id = DEFAULT_LIVE_ADMOB_APP_ID
            if not (cfg.admob_banner_id or "").strip() or (cfg.admob_banner_id or "").strip() in LEGACY_TEST_ADMOB_IDS:
                cfg.admob_banner_id = DEFAULT_LIVE_ADMOB_BANNER_ID
            if not (cfg.admob_interstitial_id or "").strip() or (cfg.admob_interstitial_id or "").strip() in LEGACY_TEST_ADMOB_IDS:
                cfg.admob_interstitial_id = DEFAULT_LIVE_ADMOB_INTERSTITIAL_ID
            if not (cfg.admob_app_open_id or "").strip() or (cfg.admob_app_open_id or "").strip() in LEGACY_TEST_ADMOB_IDS:
                cfg.admob_app_open_id = DEFAULT_LIVE_ADMOB_APP_OPEN_ID

        # One-time purge of pre-v2.0.42 unlocated WebView observed cache (e.g. Delhi-default Blinkit ₹31 / BigBasket ₹34 on 482001)
        try:
            db.query(LiveObservedPrice).filter(
                LiveObservedPrice.updated_at < datetime(2026, 12, 1, 6, 30, 0)
            ).delete(synchronize_session=False)
        except Exception:
            pass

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
                        eta_label="10–15 mins",
                        brand_color="#2874F0",
                    ),
                    MarketplaceStore(
                        name="Instamart",
                        category="grocery",
                        base_search_url="https://www.swiggy.com/instamart/search?query=",
                        eta_label="10–15 mins",
                        brand_color="#FC8019",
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
                    # Food & Dining Delivery Stores
                    MarketplaceStore(
                        name="Swiggy",
                        category="food",
                        base_search_url="https://www.swiggy.com/search?query=",
                        eta_label="25–35 mins",
                        brand_color="#FC8019",
                    ),
                    MarketplaceStore(
                        name="Zomato",
                        category="food",
                        base_search_url="https://www.zomato.com/search?q=",
                        eta_label="25–40 mins",
                        brand_color="#E23744",
                    ),
                ]
            )
        else:
            # Auto-ensure Flipkart Minutes (10–15 mins, #2874F0), Instamart, Swiggy, and Zomato exist on existing DBs
            fm_store = (
                db.query(MarketplaceStore)
                .filter(MarketplaceStore.name == "Flipkart Minutes")
                .first()
            )
            if not fm_store:
                db.add(
                    MarketplaceStore(
                        name="Flipkart Minutes",
                        category="grocery",
                        base_search_url="https://www.flipkart.com/search?q=",
                        eta_label="10–15 mins",
                        brand_color="#2874F0",
                        is_active=True,
                    )
                )
            else:
                if fm_store.eta_label in ("12 mins", "10 mins", ""):
                    fm_store.eta_label = "10–15 mins"
                if fm_store.brand_color in ("#2563EB", ""):
                    fm_store.brand_color = "#2874F0"

            instamart_store = (
                db.query(MarketplaceStore)
                .filter(MarketplaceStore.name == "Instamart")
                .first()
            )
            if not instamart_store:
                db.add(
                    MarketplaceStore(
                        name="Instamart",
                        category="grocery",
                        base_search_url="https://www.swiggy.com/instamart/search?query=",
                        eta_label="10–15 mins",
                        brand_color="#FC8019",
                        is_active=True,
                    )
                )

            for extra_name, extra_cat, extra_url, extra_eta, extra_color in (
                ("Swiggy", "food", "https://www.swiggy.com/search?query=", "25–35 mins", "#FC8019"),
                ("Zomato", "food", "https://www.zomato.com/search?q=", "25–40 mins", "#E23744"),
                ("JioMart", "grocery", "https://www.jiomart.com/search/", "2-4 Hours", "#0078AD"),
                ("Ajio", "fashion", "https://www.ajio.com/search/?text=", "2-4 Days", "#2C4152"),
                ("Croma", "electronics", "https://www.croma.com/searchB?q=", "1-2 Days", "#12B886"),
                ("Reliance Digital", "electronics", "https://www.reliancedigital.in/search?q=", "1-3 Days", "#E42529"),
            ):
                if not db.query(MarketplaceStore).filter(MarketplaceStore.name == extra_name).first():
                    db.add(
                        MarketplaceStore(
                            name=extra_name,
                            category=extra_cat,
                            base_search_url=extra_url,
                            eta_label=extra_eta,
                            brand_color=extra_color,
                            is_active=True,
                        )
                    )

        # Seed default fallback Admin credential only when no ENV password or DB hash exists
        try:
            env_admin_pw = os.getenv("ADMIN_PASSWORD", "").strip()
            fallback_pw = os.getenv("ADMIN_FALLBACK_PASSWORD", "Jhatpat@2026").strip()
            if cfg and not env_admin_pw and not (cfg.admin_password_hash or "").strip() and fallback_pw:
                cfg.admin_password_hash = hash_admin_password(fallback_pw)
        except Exception:
            pass

        # Purge ALL legacy hardcoded fake vouchers, fake promo codes (BLINKUPI50 etc.),
        # legacy coupon scratch claims, and placeholder flash deals cleanly on startup
        try:
            db.query(Voucher).filter(
                Voucher.coupon_code.in_(list(LEGACY_FAKE_VOUCHER_CODES))
            ).delete(synchronize_session=False)
            db.query(PromoCoupon).filter(
                PromoCoupon.code.in_(list(SEEDED_FAKE_COUPON_CODES))
            ).delete(synchronize_session=False)
            db.query(ScratchClaim).filter(
                ScratchClaim.coupon_code != ""
            ).delete(synchronize_session=False)
            db.query(DealNotification).filter(
                DealNotification.title == "⚡ Flash Deal: Aashirvaad Atta 5kg"
            ).delete(synchronize_session=False)
        except Exception:
            pass

        db.commit()
    finally:
        db.close()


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


init_db()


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


ADMIN_SESSION_COOKIE_NAME = "jhatpat_admin_token"
ADMIN_SESSION_TTL_SECONDS = 7 * 24 * 60 * 60


def admin_username_matches(submitted: Optional[str], expected_user: str) -> bool:
    clean = (submitted or "").strip().lower()
    if not clean:
        return False
    allowed = {expected_user.strip().lower()}
    admin_email = os.getenv("ADMIN_EMAIL", "akashtyagi534@gmail.com").strip().lower()
    if admin_email:
        allowed.add(admin_email)
    if expected_user.strip().lower() == "admin":
        allowed.add("admin@jhatpatcompare.com")
    return any(secrets.compare_digest(clean.encode("utf-8"), candidate.encode("utf-8")) for candidate in allowed)


def get_active_admin_secret() -> tuple[str, str, str]:
    """Returns (expected_username, env_password, db_password_hash)."""
    expected_user = os.getenv("ADMIN_USERNAME", "admin").strip() or "admin"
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
    raw = password or ""
    candidates = [raw]
    stripped = raw.strip()
    if stripped and stripped != raw:
        candidates.append(stripped)
    for pw in candidates:
        if env_pass and secrets.compare_digest(pw.encode("utf-8"), env_pass.encode("utf-8")):
            return True
        if not env_pass and stored_hash and verify_admin_password_hash(pw, stored_hash):
            return True
    return False


def create_admin_session_token(username: str, signing_material: str) -> str:
    exp = int(time.time()) + ADMIN_SESSION_TTL_SECONDS
    norm_user = (username or "admin").strip().lower()
    payload = f"{norm_user}:{exp}"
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
        if not admin_username_matches(user, expected_user):
            return False
        expected_sig = hmac.new(
            signing_material.encode("utf-8"), f"{user}:{exp_str}".encode("utf-8"), hashlib.sha256
        ).hexdigest()
        return hmac.compare_digest(sig, expected_sig)
    except Exception:
        return False


def try_verify_admin(
    request: Request,
    credentials: Optional[HTTPBasicCredentials] = None,
) -> Optional[str]:
    expected_user, env_pass, stored_hash = get_active_admin_secret()
    signing_material = env_pass or stored_hash
    if not signing_material:
        return None

    auth_header = request.headers.get("authorization", "").strip()
    if auth_header.lower().startswith("bearer "):
        token = auth_header[7:].strip()
        if token and verify_admin_session_token(token, expected_user, signing_material):
            return expected_user
        return None

    cookie_token = (request.cookies.get(ADMIN_SESSION_COOKIE_NAME) or "").strip()
    if cookie_token and verify_admin_session_token(cookie_token, expected_user, signing_material):
        return expected_user

    if credentials is not None:
        user_ok = admin_username_matches(credentials.username, expected_user)
        pass_ok = check_admin_password(credentials.password, env_pass, stored_hash)
        if user_ok and pass_ok:
            return (credentials.username or expected_user).strip().lower()

    if auth_header.lower().startswith("basic "):
        try:
            raw_b64 = auth_header[6:].strip()
            decoded = base64.b64decode(raw_b64).decode("utf-8")
            if ":" in decoded:
                u, p = decoded.split(":", 1)
                if admin_username_matches(u, expected_user) and check_admin_password(p, env_pass, stored_hash):
                    return u.strip().lower()
        except Exception:
            pass
    return None


def verify_admin(
    request: Request,
    credentials: Optional[HTTPBasicCredentials] = Depends(security),
) -> str:
    expected_user, env_pass, stored_hash = get_active_admin_secret()
    signing_material = env_pass or stored_hash
    if not signing_material:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Admin password not configured yet. Set ADMIN_PASSWORD in Render or complete one-time setup in the app.",
        )

    authed = try_verify_admin(request, credentials)
    if authed:
        return authed

    auth_header = request.headers.get("authorization", "").strip()
    if auth_header.lower().startswith("bearer "):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Admin session expired or invalid. Please log in again.",
        )

    raise HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Invalid admin username or password.",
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


def _resolve_cuelinks_pub_id(cfg: Optional[AppConfig] = None) -> str:
    db_pub = (getattr(cfg, "cuelinks_pub_id", "") or "").strip() if cfg is not None else ""
    if not db_pub and cfg is None:
        try:
            sess = SessionLocal()
            try:
                row = sess.query(AppConfig).order_by(AppConfig.id.asc()).first()
                db_pub = (getattr(row, "cuelinks_pub_id", "") or "").strip() if row else ""
            finally:
                sess.close()
        except Exception:
            db_pub = ""
    if db_pub:
        return db_pub
    return os.getenv("CUELINKS_PUB_ID", "").strip()


def _apply_store_affiliate_tags(target_url: str, cfg: Optional[AppConfig]) -> str:
    """Injects configured direct store affiliate tags (Amazon/Flipkart/Meesho/Myntra/JioMart)."""
    if not cfg or not is_safe_http_url(target_url):
        return target_url
    try:
        from urllib.parse import parse_qsl, urlunparse
        parsed = urlparse(target_url)
        host = (parsed.netloc or "").lower()
        params = dict(parse_qsl(parsed.query, keep_blank_values=True))
        changed = False
        amz_tag = (getattr(cfg, "amazon_associate_tag", "") or os.getenv("AMAZON_ASSOCIATE_TAG", "")).strip()
        fk_aff = (getattr(cfg, "flipkart_affiliate_id", "") or os.getenv("FLIPKART_AFFILIATE_ID", "")).strip()
        meesho_aff = (getattr(cfg, "meesho_affiliate_id", "") or os.getenv("MEESHO_AFFILIATE_ID", "")).strip()
        myntra_aff = (getattr(cfg, "myntra_affiliate_id", "") or os.getenv("MYNTRA_AFFILIATE_ID", "")).strip()
        jiomart_aff = (getattr(cfg, "jiomart_affiliate_id", "") or os.getenv("JIOMART_AFFILIATE_ID", "")).strip()

        if "amazon." in host and amz_tag and not params.get("tag"):
            params["tag"] = amz_tag
            changed = True
        elif "flipkart." in host and fk_aff and not params.get("affid"):
            params["affid"] = fk_aff
            changed = True
        elif "meesho." in host and meesho_aff and not params.get("utm_source"):
            params["utm_source"] = meesho_aff
            changed = True
        elif "myntra." in host and myntra_aff and not params.get("utm_source"):
            params["utm_source"] = myntra_aff
            changed = True
        elif "jiomart." in host and jiomart_aff and not params.get("utm_source"):
            params["utm_source"] = jiomart_aff
            changed = True

        if not changed:
            return target_url
        return urlunparse(parsed._replace(query=urlencode(params)))
    except Exception:
        return target_url


def wrap_cuelinks_affiliate_url(target_url: str, cfg: AppConfig) -> str:
    """Applies store affiliate tags and wraps outgoing store links in Cuelinks redirector."""
    if not is_safe_http_url(target_url):
        return ""
    tagged_url = _apply_store_affiliate_tags(target_url, cfg)
    pub_id = _resolve_cuelinks_pub_id(cfg)
    if not pub_id:
        return tagged_url
    if "linksredirect.com" in tagged_url:
        return tagged_url
    encoded = quote(tagged_url, safe="")
    return f"https://linksredirect.com/?cid={quote_plus(pub_id)}&source=linkkit&url={encoded}"


# ---------------------------------------------------------------------------
# 15-MINUTE IN-MEMORY + DISK JSON SWR CACHE & RAPIDAPI / BLINKIT COOLDOWNS
# ---------------------------------------------------------------------------
_SWR_CACHE_DIR = "/tmp/jhatpat_swr_cache"
_SWR_MEM_CACHE: dict[str, tuple[float, Any]] = {}
_SWR_REFRESHING_KEYS: set[str] = set()
_RAPIDAPI_HOST_COOLDOWNS: dict[str, tuple[float, int, str]] = {}
_BLINKIT_CLOUD_COOLDOWN_UNTIL: float = 0.0
_BLINKIT_CLOUD_LAST_REASON: str = ""


def _is_rapidapi_host_blocked(host: str) -> Optional[tuple[int, str]]:
    clean = (host or "").strip().lower()
    if not clean:
        return None
    entry = _RAPIDAPI_HOST_COOLDOWNS.get(clean)
    if entry and entry[0] > time.time():
        return entry[1], entry[2]
    if entry:
        _RAPIDAPI_HOST_COOLDOWNS.pop(clean, None)
    return None


def _mark_rapidapi_host_blocked(host: str, status_code: int, message: str) -> None:
    clean = (host or "").strip().lower()
    if not clean:
        return
    ttl = 900.0 if status_code in (401, 403) else 300.0
    _RAPIDAPI_HOST_COOLDOWNS[clean] = (time.time() + ttl, status_code, message[:200])


def _swr_disk_path(key: str) -> str:
    digest = hashlib.sha256(key.encode("utf-8")).hexdigest()[:32]
    return os.path.join(_SWR_CACHE_DIR, f"{digest}.json")


def _swr_cache_get(
    key: str,
    fresh_ttl: float = 900.0,
    stale_ttl: float = 7200.0,
) -> tuple[Optional[Any], bool]:
    """Returns (cached_payload, is_stale) using 15m fresh memory+disk cache."""
    now = time.time()
    mem = _SWR_MEM_CACHE.get(key)
    if mem:
        age = now - mem[0]
        if age <= fresh_ttl:
            return json.loads(json.dumps(mem[1])), False
        if age <= stale_ttl:
            return json.loads(json.dumps(mem[1])), True

    path = _swr_disk_path(key)
    if os.path.exists(path):
        try:
            with open(path, "r", encoding="utf-8") as f:
                disk_obj = json.load(f)
            ts = float(disk_obj.get("ts") or 0.0)
            payload = disk_obj.get("payload")
            if payload is not None:
                _SWR_MEM_CACHE[key] = (ts, payload)
                age = now - ts
                if age <= fresh_ttl:
                    return json.loads(json.dumps(payload)), False
                if age <= stale_ttl:
                    return json.loads(json.dumps(payload)), True
        except Exception:
            pass
    return None, False


def _swr_cache_set(key: str, payload: Any) -> None:
    now = time.time()
    if len(_SWR_MEM_CACHE) > 200:
        _SWR_MEM_CACHE.clear()
    _SWR_MEM_CACHE[key] = (now, payload)
    try:
        os.makedirs(_SWR_CACHE_DIR, exist_ok=True)
        path = _swr_disk_path(key)
        tmp = f"{path}.{os.getpid()}.tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump({"ts": now, "payload": payload}, f)
        os.replace(tmp, path)
    except Exception:
        pass


def _invalidate_feed_caches() -> None:
    _SWR_MEM_CACHE.clear()
    _CUELINKS_LIVE_CACHE.update({"ts": 0.0, "offers": [], "coupons": []})
    _VERIFIED_LIVE_DEALS_CACHE.clear()
    _TRENDING_FEED_CACHE.clear()
    _RAPIDAPI_HOST_COOLDOWNS.clear()
    try:
        if os.path.isdir(_SWR_CACHE_DIR):
            for fn in os.listdir(_SWR_CACHE_DIR):
                if fn.endswith(".json"):
                    try:
                        os.remove(os.path.join(_SWR_CACHE_DIR, fn))
                    except Exception:
                        pass
    except Exception:
        pass


# ---------------------------------------------------------------------------
# ADMIN LIVE SYSTEM HEALTH, API KEY TELEMETRY & ERROR LOGGING
# ---------------------------------------------------------------------------
RECENT_API_ERRORS_DEQUE: deque[dict[str, Any]] = deque(maxlen=20)
_MONITORED_SCRAPER_STORES = ("Amazon", "Flipkart", "Myntra", "BigBasket", "Blinkit", "Zepto")
SCRAPER_ENGINE_STATS: dict[str, dict[str, Any]] = {
    store: {
        "store": store,
        "status": "unknown",
        "latency_ms": None,
        "last_checked_at": None,
        "success_count": 0,
        "failure_count": 0,
        "last_error": "",
    }
    for store in _MONITORED_SCRAPER_STORES
}


def resolve_public_base_url(request: Optional[Request] = None) -> str:
    if request is not None:
        fwd_host = (request.headers.get("x-forwarded-host") or "").split(",")[0].strip()
        fwd_proto = (request.headers.get("x-forwarded-proto") or "").split(",")[0].strip().lower()
        if fwd_host and "localhost" not in fwd_host.lower():
            return f"{fwd_proto or 'https'}://{fwd_host}".rstrip("/")
    return os.getenv("PUBLIC_BASE_URL", "https://jhatpatcompare.onrender.com").strip().rstrip("/")


def _classify_http_key_failure(key_name: str, status_code: int, body_snippet: str = "") -> str:
    if status_code in (401, 403):
        return f"{key_name} failed: Invalid, expired, or unauthorized API key (HTTP {status_code})"
    if status_code == 429:
        return f"{key_name} failed: Quota or rate limit exceeded (HTTP 429)"
    if status_code >= 500:
        return f"{key_name} failed: Upstream server unavailable (HTTP {status_code})"
    clean_snip = re.sub(r"\s+", " ", (body_snippet or "")).strip()[:120]
    suffix = f" ({clean_snip})" if clean_snip else ""
    return f"{key_name} failed: HTTP {status_code}{suffix}"


def _canonical_scraper_store_name(raw_name: str) -> Optional[str]:
    low = (raw_name or "").strip().lower()
    if not low:
        return None
    for store in _MONITORED_SCRAPER_STORES:
        if store.lower() in low:
            return store
    return None


def record_api_error(service_key: str, error_message: str, status_level: str = "error") -> None:
    clean_key = (service_key or "SYSTEM").strip()[:80]
    clean_msg = re.sub(r"\s+", " ", (error_message or "Unknown error")).strip()[:500]
    now_dt = datetime.now(timezone.utc)
    now_iso = now_dt.isoformat()

    if RECENT_API_ERRORS_DEQUE:
        newest = RECENT_API_ERRORS_DEQUE[0]
        if (
            newest.get("service_key") == clean_key
            and newest.get("error_message") == clean_msg
            and (now_dt.timestamp() - float(newest.get("_ts") or 0.0)) < 3.0
        ):
            return

    entry = {
        "service_key": clean_key,
        "status": status_level,
        "error_message": clean_msg,
        "timestamp": now_iso,
        "_ts": now_dt.timestamp(),
    }
    RECENT_API_ERRORS_DEQUE.appendleft(entry)

    try:
        db = SessionLocal()
        try:
            db.add(
                SystemErrorLog(
                    service_key=clean_key,
                    status=status_level[:20],
                    error_message=clean_msg,
                    created_at=now_dt.replace(tzinfo=None),
                )
            )
            db.commit()
            old_ids = [
                r[0]
                for r in db.query(SystemErrorLog.id)
                .order_by(SystemErrorLog.id.desc())
                .offset(50)
                .all()
            ]
            if old_ids:
                db.query(SystemErrorLog).filter(SystemErrorLog.id.in_(old_ids)).delete(
                    synchronize_session=False
                )
                db.commit()
        finally:
            db.close()
    except Exception:
        pass


def get_recent_api_errors(db: Optional[Any] = None, limit: int = 20) -> list[dict[str, Any]]:
    if not RECENT_API_ERRORS_DEQUE:
        own_db = db is None
        sess = db or SessionLocal()
        try:
            rows = (
                sess.query(SystemErrorLog)
                .order_by(SystemErrorLog.id.desc())
                .limit(limit)
                .all()
            )
            for r in rows:
                RECENT_API_ERRORS_DEQUE.append(
                    {
                        "service_key": r.service_key,
                        "status": r.status or "error",
                        "error_message": r.error_message,
                        "timestamp": r.created_at.replace(tzinfo=timezone.utc).isoformat()
                        if r.created_at
                        else "",
                        "_ts": r.created_at.timestamp() if r.created_at else 0.0,
                    }
                )
        except Exception:
            pass
        finally:
            if own_db:
                sess.close()

    return [
        {
            "service_key": e["service_key"],
            "status": e.get("status", "error"),
            "error_message": e["error_message"],
            "timestamp": e["timestamp"],
        }
        for e in list(RECENT_API_ERRORS_DEQUE)[:limit]
    ]


def _record_scraper_stat(
    store_name: str,
    ok: bool,
    latency_ms: Optional[int],
    error_msg: str = "",
    *,
    log_error: bool = True,
) -> None:
    canon = _canonical_scraper_store_name(store_name)
    if not canon:
        return
    bucket = SCRAPER_ENGINE_STATS[canon]
    now_iso = datetime.now(timezone.utc).isoformat()
    bucket["status"] = "working" if ok else "fallback"
    bucket["latency_ms"] = latency_ms
    bucket["last_checked_at"] = now_iso
    if ok:
        bucket["success_count"] = int(bucket.get("success_count") or 0) + 1
        bucket["last_error"] = ""
    else:
        bucket["failure_count"] = int(bucket.get("failure_count") or 0) + 1
        bucket["last_error"] = (error_msg or f"{canon} direct fetch unavailable — fallback active")[:250]
        if log_error:
            record_api_error(f"SCRAPER_{canon.upper()}", bucket["last_error"], status_level="warning")


def apply_price_markup(base_price: float, cfg: AppConfig, store_markup: float = 0.0) -> tuple[float, float]:
    if cfg.markup_type == "percent":
        raw_selling = base_price + (base_price * (cfg.markup_value / 100.0)) + store_markup
    else:
        raw_selling = base_price + cfg.markup_value + store_markup
    selling = float(max(1, round(raw_selling)))
    return selling, selling


def apply_catalog_price_accurate(
    base_price: float,
    cfg: AppConfig,
    store_markup: float = 0.0,
    explicit_mrp: float = 0.0,
) -> tuple[float, float]:
    if cfg.markup_type == "percent":
        raw_selling = base_price + (base_price * (cfg.markup_value / 100.0)) + store_markup
    else:
        raw_selling = base_price + cfg.markup_value + store_markup
    selling = float(max(1, round(raw_selling)))
    if explicit_mrp > 0:
        mrp = float(max(selling, round(explicit_mrp)))
        return mrp, selling
    return selling, selling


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
    # Exact Smartphone Models (Amazon & Flipkart — never fake grocery prices)
    {
        "exact_keywords": ("iphone 13", "apple iphone 13", "apple iphone 13 128gb", "apple iphone 13 (128gb)"),
        "suggestion_aliases": ("iphone", "apple", "mobile", "phone", "smartphone", "ios"),
        "category": "electronics",
        "brand": "Apple",
        "variant": "128GB",
        "title": "Apple iPhone 13 (128GB)",
        "search_query": "Apple iPhone 13 128GB",
        "image_query": "iPhone 13 smartphone",
        "mrp": 59900.0,
        "rates": {"Amazon": 44999.0, "Flipkart": 43999.0},
    },
    {
        "exact_keywords": ("iphone 14", "apple iphone 14", "apple iphone 14 128gb", "apple iphone 14 (128gb)"),
        "suggestion_aliases": ("iphone", "apple", "mobile", "phone", "smartphone", "ios"),
        "category": "electronics",
        "brand": "Apple",
        "variant": "128GB",
        "title": "Apple iPhone 14 (128GB)",
        "search_query": "Apple iPhone 14 128GB",
        "image_query": "iPhone 14 smartphone",
        "mrp": 69900.0,
        "rates": {"Amazon": 54999.0, "Flipkart": 52999.0},
    },
    {
        "exact_keywords": ("iphone 15", "apple iphone 15", "apple iphone 15 128gb", "apple iphone 15 (128gb)"),
        "suggestion_aliases": ("iphone", "apple", "mobile", "phone", "smartphone", "ios"),
        "category": "electronics",
        "brand": "Apple",
        "variant": "128GB",
        "title": "Apple iPhone 15 (128GB)",
        "search_query": "Apple iPhone 15 128GB",
        "image_query": "iPhone 15 smartphone",
        "mrp": 79900.0,
        "rates": {"Amazon": 73999.0, "Flipkart": 74900.0},
    },
    {
        "exact_keywords": ("iphone 16", "apple iphone 16", "apple iphone 16 128gb", "apple iphone 16 (128gb)"),
        "suggestion_aliases": ("iphone", "apple", "mobile", "phone", "smartphone", "ios"),
        "category": "electronics",
        "brand": "Apple",
        "variant": "128GB",
        "title": "Apple iPhone 16 (128GB)",
        "search_query": "Apple iPhone 16 128GB",
        "image_query": "iPhone 16 smartphone",
        "mrp": 79900.0,
        "rates": {"Amazon": 74900.0, "Flipkart": 73999.0},
    },
    {
        "exact_keywords": ("redmi 13c", "redmi 13c 5g", "redmi 13c 5g 6gb 128gb", "redmi 13c 5g (6gb, 128gb)"),
        "suggestion_aliases": ("redmi", "xiaomi", "mi", "mobile", "phone", "smartphone", "5g mobile"),
        "category": "electronics",
        "brand": "Redmi",
        "variant": "6GB, 128GB",
        "title": "Redmi 13C 5G (6GB, 128GB)",
        "search_query": "Redmi 13C 5G 6GB 128GB",
        "image_query": "Xiaomi Redmi smartphone",
        "mrp": 13999.0,
        "rates": {"Amazon": 10499.0, "Flipkart": 10299.0},
    },
    {
        "exact_keywords": ("redmi note 13", "redmi note 13 5g", "redmi note 13 5g 6gb 128gb", "redmi note 13 5g (6gb, 128gb)"),
        "suggestion_aliases": ("redmi", "xiaomi", "mi", "mobile", "phone", "smartphone", "5g"),
        "category": "electronics",
        "brand": "Redmi",
        "variant": "6GB, 128GB",
        "title": "Redmi Note 13 5G (6GB, 128GB)",
        "search_query": "Redmi Note 13 5G 6GB 128GB",
        "image_query": "Redmi Note smartphone",
        "mrp": 20999.0,
        "rates": {"Amazon": 14499.0, "Flipkart": 13980.0},
    },
    {
        "exact_keywords": ("vivo t4x", "vivo t4x 5g", "vivo t4x 5g 8gb 128gb", "vivo t4x 5g (8gb, 128gb)"),
        "suggestion_aliases": ("vivo", "mobile", "phone", "smartphone", "5g mobile"),
        "category": "electronics",
        "brand": "vivo",
        "variant": "8GB, 128GB",
        "title": "vivo T4x 5G (8GB, 128GB)",
        "search_query": "vivo T4x 5G 8GB 128GB",
        "image_query": "Vivo smartphone",
        "mrp": 19999.0,
        "rates": {"Flipkart": 14999.0, "Amazon": 15499.0},
    },
    {
        "exact_keywords": ("samsung galaxy s23", "galaxy s23", "samsung s23", "samsung galaxy s23 (8gb, 128gb)"),
        "suggestion_aliases": ("samsung", "galaxy", "s23", "mobile", "phone", "smartphone", "android"),
        "category": "electronics",
        "brand": "Samsung",
        "variant": "8GB, 128GB",
        "title": "Samsung Galaxy S23 (8GB, 128GB)",
        "search_query": "Samsung Galaxy S23 8GB 128GB",
        "image_query": "Samsung Galaxy S23",
        "mrp": 89999.0,
        "rates": {"Amazon": 44999.0, "Flipkart": 43999.0},
    },
    {
        "exact_keywords": ("samsung galaxy m35", "galaxy m35", "samsung m35", "samsung galaxy m35 5g (6gb, 128gb)"),
        "suggestion_aliases": ("samsung", "galaxy", "m35", "mobile", "phone", "smartphone"),
        "category": "electronics",
        "brand": "Samsung",
        "variant": "6GB, 128GB",
        "title": "Samsung Galaxy M35 5G (6GB, 128GB)",
        "search_query": "Samsung Galaxy M35 5G 6GB 128GB",
        "image_query": "Samsung Galaxy smartphone",
        "mrp": 24999.0,
        "rates": {"Amazon": 14999.0, "Flipkart": 15490.0},
    },
    {
        "exact_keywords": ("oneplus nord ce 4 lite", "nord ce 4 lite", "oneplus nord ce 4 lite 5g (8gb, 128gb)"),
        "suggestion_aliases": ("oneplus", "nord", "mobile", "phone", "smartphone", "5g"),
        "category": "electronics",
        "brand": "OnePlus",
        "variant": "8GB, 128GB",
        "title": "OnePlus Nord CE 4 Lite 5G (8GB, 128GB)",
        "search_query": "OnePlus Nord CE 4 Lite 5G 128GB",
        "image_query": "OnePlus Nord smartphone",
        "mrp": 20999.0,
        "rates": {"Amazon": 17999.0, "Flipkart": 18299.0},
    },
    {
        "exact_keywords": ("realme narzo 70x", "narzo 70x", "realme narzo 70x 5g (6gb, 128gb)"),
        "suggestion_aliases": ("realme", "narzo", "mobile", "phone", "smartphone", "5g"),
        "category": "electronics",
        "brand": "Realme",
        "variant": "6GB, 128GB",
        "title": "Realme Narzo 70x 5G (6GB, 128GB)",
        "search_query": "Realme Narzo 70x 5G 128GB",
        "image_query": "Realme smartphone",
        "mrp": 16999.0,
        "rates": {"Amazon": 12499.0, "Flipkart": 12999.0},
    },
    {
        "exact_keywords": ("boat airdopes 141", "airdopes 141", "boat airdopes 141 anc tws earbuds"),
        "suggestion_aliases": ("earbuds", "boat", "airdopes", "tws", "bluetooth earbuds", "headphones"),
        "category": "electronics",
        "brand": "boAt",
        "variant": "ANC 42H",
        "title": "boAt Airdopes 141 ANC TWS Earbuds",
        "search_query": "boAt Airdopes 141 ANC Earbuds",
        "image_query": "wireless earbuds headphones",
        "mrp": 5990.0,
        "rates": {"Amazon": 1599.0, "Flipkart": 1699.0, "Blinkit": 1699.0, "Zepto": 1699.0},
    },
    {
        "exact_keywords": ("oneplus nord buds 2r", "nord buds 2r", "oneplus nord buds 2r tws earbuds"),
        "suggestion_aliases": ("earbuds", "oneplus buds", "tws", "bluetooth earbuds", "airpods"),
        "category": "electronics",
        "brand": "OnePlus",
        "variant": "38H Playback",
        "title": "OnePlus Nord Buds 2r TWS Earbuds",
        "search_query": "OnePlus Nord Buds 2r Earbuds",
        "image_query": "wireless earbuds headphones",
        "mrp": 2299.0,
        "rates": {"Amazon": 1799.0, "Flipkart": 1749.0, "Blinkit": 1899.0},
    },

    # Morning Essentials (Verified Against Live Blinkit, Zepto, BigBasket, Flipkart Minutes & Instamart)
    {
        "exact_keywords": ("amul taaza toned milk 1l", "amul taaza homogenised toned milk 1l", "amul taaza tetra 1l", "amul milk 1l", "toned milk 1l", "amul taaza 1l"),
        "suggestion_aliases": ("milk", "amul milk", "toned milk", "taaza", "doodh", "dairy", "tetra milk"),
        "category": "grocery",
        "brand": "Amul",
        "variant": "1L Tetra",
        "title": "Amul Taaza Toned Milk 1L",
        "search_query": "Amul Taaza Toned Milk 1L",
        "image_query": "milk glass bottle dairy",
        "mrp": 80.0,
        "rates": {"Blinkit": 80.0, "Zepto": 80.0, "Instamart": 80.0, "BigBasket": 80.0, "Flipkart Minutes": 80.0},
    },
    {
        "exact_keywords": ("amul taaza toned milk 1l pouch", "amul taaza milk 1l pouch", "amul milk 1l pouch", "taaza 1l pouch"),
        "suggestion_aliases": ("milk", "amul milk pouch", "taaza pouch 1l", "dairy"),
        "category": "grocery",
        "brand": "Amul",
        "variant": "1L Pouch",
        "title": "Amul Taaza Toned Milk 1L (Pouch)",
        "search_query": "Amul Taaza Toned Milk 1L Pouch",
        "image_query": "milk glass bottle dairy",
        "mrp": 64.0,
        "rates": {"BigBasket": 61.0, "Flipkart Minutes": 61.0, "Zepto": 62.0, "Blinkit": 62.0, "Instamart": 62.0},
    },
    {
        "exact_keywords": ("amul taaza toned milk 500ml", "amul milk 500ml", "toned milk 500ml", "amul taaza 500ml", "amul milk", "toned milk"),
        "suggestion_aliases": ("milk", "amul milk", "toned milk", "taaza", "doodh", "dairy"),
        "category": "grocery",
        "brand": "Amul",
        "variant": "500ml",
        "title": "Amul Taaza Toned Milk 500ml",
        "search_query": "Amul Taaza Toned Milk 500ml",
        "image_query": "milk glass bottle dairy",
        "mrp": 30.0,
        "rates": {"Flipkart Minutes": 27.0, "BigBasket": 27.0, "Zepto": 28.0, "Instamart": 29.0, "Blinkit": 30.0},
    },
    {
        "exact_keywords": ("amul gold full cream milk 1l", "amul gold milk 1l", "full cream milk 1l", "amul gold 1l"),
        "suggestion_aliases": ("milk", "amul gold", "full cream milk", "doodh"),
        "category": "grocery",
        "brand": "Amul",
        "variant": "1L",
        "title": "Amul Gold Full Cream Milk 1L",
        "search_query": "Amul Gold Full Cream Milk 1L",
        "image_query": "milk glass bottle dairy",
        "mrp": 86.0,
        "rates": {"Blinkit": 86.0, "Zepto": 86.0, "Flipkart Minutes": 86.0, "Instamart": 86.0, "BigBasket": 84.0},
    },
    {
        "exact_keywords": ("amul gold full cream milk 500ml", "amul gold milk 500ml", "amul gold 500ml", "full cream milk 500ml"),
        "suggestion_aliases": ("milk", "amul gold 500ml", "full cream milk", "doodh"),
        "category": "grocery",
        "brand": "Amul",
        "variant": "500ml",
        "title": "Amul Gold Full Cream Milk 500ml",
        "search_query": "Amul Gold Full Cream Milk 500ml",
        "image_query": "milk glass bottle dairy",
        "mrp": 37.0,
        "rates": {"Flipkart Minutes": 34.0, "BigBasket": 34.0, "Zepto": 36.0, "Blinkit": 37.0, "Instamart": 37.0},
    },
    {
        "exact_keywords": ("harvest gold white bread 400g", "white bread 400g", "harvest gold bread", "white bread"),
        "suggestion_aliases": ("bread", "white bread", "harvest gold", "breakfast"),
        "category": "grocery",
        "brand": "Harvest Gold",
        "variant": "400g",
        "title": "Harvest Gold White Bread 400g",
        "search_query": "Harvest Gold White Bread 400g",
        "image_query": "sliced white bread loaf",
        "mrp": 45.0,
        "rates": {"Blinkit": 40.0, "Zepto": 42.0, "BigBasket": 42.0, "Flipkart Minutes": 40.0, "Instamart": 43.0},
    },
    {
        "exact_keywords": ("farm fresh white eggs 12 pcs", "farm fresh eggs 12 pcs", "white eggs 12 pcs", "eggs 12 pcs"),
        "suggestion_aliases": ("eggs", "egg", "white eggs", "tray", "breakfast"),
        "category": "grocery",
        "brand": "Farm Fresh",
        "variant": "12 pcs",
        "title": "Farm Fresh White Eggs 12 pcs",
        "search_query": "Farm Fresh White Eggs 12 pcs",
        "image_query": "Eggs as food",
        "mrp": 120.0,
        "rates": {"Blinkit": 96.0, "Zepto": 94.0, "BigBasket": 92.0, "Flipkart Minutes": 90.0, "Instamart": 95.0},
    },
    {
        "exact_keywords": ("amul pasteurised butter 100g", "amul butter 100g", "amul salted butter 100g", "amul butter"),
        "suggestion_aliases": ("butter", "amul butter", "salted butter", "dairy"),
        "category": "grocery",
        "brand": "Amul",
        "variant": "100g",
        "title": "Amul Pasteurised Butter 100g",
        "search_query": "Amul Pasteurised Butter 100g",
        "image_query": "Butter dish",
        "mrp": 62.0,
        "rates": {"Blinkit": 60.0, "Zepto": 59.0, "BigBasket": 60.0, "Flipkart Minutes": 58.0, "Instamart": 60.0},
    },
    {
        "exact_keywords": ("tata tea gold assam leaf tea 250g", "tata tea gold 250g", "tata tea gold"),
        "suggestion_aliases": ("tea", "coffee", "chai", "tata tea", "tea/coffee"),
        "category": "grocery",
        "brand": "Tata Tea",
        "variant": "250g",
        "title": "Tata Tea Gold Assam Leaf Tea 250g",
        "search_query": "Tata Tea Gold 250g",
        "image_query": "Masala chai",
        "mrp": 160.0,
        "rates": {"Blinkit": 160.0, "Zepto": 156.0, "BigBasket": 154.0, "Flipkart Minutes": 152.0, "Instamart": 158.0, "Amazon": 157.0},
    },
    {
        "exact_keywords": ("tata sampann thick poha 500g", "thick poha 500g", "tata sampann poha"),
        "suggestion_aliases": ("poha", "thick poha", "flattened rice", "breakfast"),
        "category": "grocery",
        "brand": "Tata Sampann",
        "variant": "500g",
        "title": "Tata Sampann Thick Poha 500g",
        "search_query": "Tata Sampann Thick Poha 500g",
        "image_query": "Poha Indian breakfast dish",
        "mrp": 59.0,
        "rates": {"Blinkit": 54.0, "Zepto": 52.0, "BigBasket": 51.0, "Flipkart Minutes": 50.0, "Instamart": 53.0, "Amazon": 55.0},
    },
    {
        "exact_keywords": ("royal gala apple 1kg", "royal gala apples 1kg", "fresh fruits shimla apples", "royal gala apple"),
        "suggestion_aliases": ("apple", "apples", "royal gala", "fruit", "fruits", "fresh fruits"),
        "category": "grocery",
        "brand": "Fresh Produce",
        "variant": "1kg",
        "title": "Royal Gala Apple 1kg",
        "search_query": "Royal Gala Apple 1kg",
        "image_query": "fresh red apples fruit",
        "mrp": 210.0,
        "rates": {"Blinkit": 189.0, "Zepto": 179.0, "BigBasket": 174.0, "Flipkart Minutes": 176.0, "Instamart": 182.0},
    },
    {
        "exact_keywords": ("shimla red apple 1kg", "shimla apple 1kg", "shimla apples 1kg", "shimla red apple"),
        "suggestion_aliases": ("apple", "apples", "shimla apple", "fruit", "fruits", "fresh fruits"),
        "category": "grocery",
        "brand": "Fresh Produce",
        "variant": "1kg",
        "title": "Shimla Red Apple 1kg",
        "search_query": "Shimla Red Apple 1kg",
        "image_query": "fresh red apples fruit",
        "mrp": 190.0,
        "rates": {"Blinkit": 169.0, "Zepto": 162.0, "BigBasket": 158.0, "Flipkart Minutes": 164.0, "Instamart": 165.0},
    },

    # Afternoon / Lunch & Kitchen Staples (Exact Pack Variants)
    {
        "exact_keywords": ("tata sampann unpolished toor dal 1kg", "tata sampann toor dal 1kg", "toor dal 1kg"),
        "suggestion_aliases": ("dal", "toor dal", "arhar dal", "lentils", "pulses"),
        "category": "grocery",
        "brand": "Tata Sampann",
        "variant": "1kg",
        "title": "Tata Sampann Unpolished Toor Dal 1kg",
        "search_query": "Tata Sampann Toor Dal 1kg",
        "image_query": "toor dal yellow lentils",
        "mrp": 254.0,
        "rates": {"Blinkit": 200.0, "Zepto": 198.0, "BigBasket": 196.0, "Flipkart Minutes": 194.0, "Instamart": 202.0, "Amazon": 204.0},
    },
    {
        "exact_keywords": ("india gate classic basmati rice 1kg", "basmati rice 1kg", "india gate basmati rice 1kg"),
        "suggestion_aliases": ("rice", "basmati rice", "india gate", "chawal"),
        "category": "grocery",
        "brand": "India Gate",
        "variant": "1kg",
        "title": "India Gate Classic Basmati Rice 1kg",
        "search_query": "India Gate Classic Basmati Rice 1kg",
        "image_query": "Basmati",
        "mrp": 273.0,
        "rates": {"Blinkit": 241.0, "Zepto": 235.0, "BigBasket": 229.0, "Flipkart Minutes": 225.0, "Instamart": 238.0, "Amazon": 234.0},
    },
    {
        "exact_keywords": ("india gate classic basmati rice 5kg", "basmati rice 5kg", "india gate basmati rice 5kg"),
        "suggestion_aliases": ("rice", "basmati rice", "india gate", "chawal"),
        "category": "grocery",
        "brand": "India Gate",
        "variant": "5kg",
        "title": "India Gate Classic Basmati Rice 5kg",
        "search_query": "India Gate Classic Basmati Rice 5kg",
        "image_query": "Basmati",
        "mrp": 1190.0,
        "rates": {"Blinkit": 995.0, "Zepto": 985.0, "BigBasket": 969.0, "Flipkart Minutes": 975.0, "Instamart": 989.0, "Amazon": 989.0},
    },
    {
        "exact_keywords": ("aashirvaad shudh chakki atta 5kg", "aashirvaad atta 5kg", "chakki atta 5kg"),
        "suggestion_aliases": ("atta", "aashirvaad", "wheat flour", "chakki atta", "flour"),
        "category": "grocery",
        "brand": "Aashirvaad",
        "variant": "5kg",
        "title": "Aashirvaad Shudh Chakki Atta 5kg",
        "search_query": "Aashirvaad Shudh Chakki Atta 5kg",
        "image_query": "Atta flour",
        "mrp": 250.0,
        "rates": {"Blinkit": 244.0, "Zepto": 242.0, "BigBasket": 239.0, "Flipkart Minutes": 236.0, "Instamart": 245.0, "Amazon": 248.0},
    },
    {
        "exact_keywords": ("aashirvaad shudh chakki atta 10kg", "aashirvaad atta 10kg", "chakki atta 10kg"),
        "suggestion_aliases": ("atta", "aashirvaad", "wheat flour", "chakki atta", "flour"),
        "category": "grocery",
        "brand": "Aashirvaad",
        "variant": "10kg",
        "title": "Aashirvaad Shudh Chakki Atta 10kg",
        "search_query": "Aashirvaad Shudh Chakki Atta 10kg",
        "image_query": "Atta flour",
        "mrp": 539.0,
        "rates": {"Blinkit": 462.0, "Zepto": 458.0, "BigBasket": 454.0, "Flipkart Minutes": 449.0, "Instamart": 460.0, "Amazon": 465.0},
    },
    {
        "exact_keywords": ("fortune chakki fresh atta 5kg", "fortune atta 5kg"),
        "suggestion_aliases": ("atta", "fortune atta", "wheat flour", "chakki"),
        "category": "grocery",
        "brand": "Fortune",
        "variant": "5kg",
        "title": "Fortune Chakki Fresh Atta 5kg",
        "search_query": "Fortune Chakki Fresh Atta 5kg",
        "image_query": "Atta flour",
        "mrp": 253.0,
        "rates": {"Blinkit": 234.0, "Zepto": 230.0, "BigBasket": 227.0, "Flipkart Minutes": 225.0, "Instamart": 232.0, "Amazon": 236.0},
    },
    {
        "exact_keywords": ("fortune sunlite refined sunflower oil 1l", "fortune sunlite sunflower oil 1l", "fortune cooking oil 1l", "sunflower oil 1l"),
        "suggestion_aliases": ("oil", "cooking oil", "sunflower oil", "fortune oil", "mustard oil"),
        "category": "grocery",
        "brand": "Fortune",
        "variant": "1L",
        "title": "Fortune Sunlite Refined Sunflower Oil 1L",
        "search_query": "Fortune Sunlite Sunflower Oil 1L",
        "image_query": "Cooking oil",
        "mrp": 230.0,
        "rates": {"Blinkit": 192.0, "Zepto": 188.0, "BigBasket": 185.0, "Flipkart Minutes": 184.0, "Instamart": 190.0, "Amazon": 189.0},
    },
    {
        "exact_keywords": ("amul malai fresh paneer 200g", "fresh paneer 200g", "amul paneer 200g"),
        "suggestion_aliases": ("paneer", "fresh paneer", "malai paneer", "cottage cheese"),
        "category": "grocery",
        "brand": "Amul",
        "variant": "200g",
        "title": "Amul Malai Fresh Paneer 200g",
        "search_query": "Amul Malai Fresh Paneer 200g",
        "image_query": "Paneer",
        "mrp": 92.0,
        "rates": {"Blinkit": 92.0, "Zepto": 91.0, "BigBasket": 90.0, "Flipkart Minutes": 89.0, "Instamart": 92.0},
    },
    {
        "exact_keywords": ("amul masti fresh pouch dahi curd 400g", "amul masti dahi curd 400g", "amul dahi curd 400g", "dahi curd 400g"),
        "suggestion_aliases": ("curd", "dahi", "yogurt", "amul masti"),
        "category": "grocery",
        "brand": "Amul",
        "variant": "400g",
        "title": "Amul Masti Fresh Pouch Dahi Curd 400g",
        "search_query": "Amul Masti Dahi Curd 400g",
        "image_query": "Dahi curd",
        "mrp": 37.0,
        "rates": {"Blinkit": 37.0, "Zepto": 36.0, "BigBasket": 36.0, "Flipkart Minutes": 35.0, "Instamart": 37.0},
    },
    {
        "exact_keywords": ("coca-cola original soft drink 750ml", "coca cola soft drink 750ml", "cold drinks coca cola", "coca cola 750ml"),
        "suggestion_aliases": ("cold drinks", "cold drink", "coca cola", "coke", "soft drink"),
        "category": "grocery",
        "brand": "Coca-Cola",
        "variant": "750ml",
        "title": "Coca-Cola Original Soft Drink 750ml",
        "search_query": "Coca Cola Soft Drink 750ml",
        "image_query": "Coca-Cola",
        "mrp": 40.0,
        "rates": {"Blinkit": 38.0, "Zepto": 39.0, "BigBasket": 38.0, "Flipkart Minutes": 37.0, "Instamart": 40.0},
    },

    # Evening Cravings & Snacks
    {
        "exact_keywords": (
            "lay's india's magic masala potato chips 80g",
            "lays magic masala 80g",
            "lay's magic masala potato chips 90g",
            "lays magic masala potato chips 90g",
            "potato chips snacks",
            "lays magic masala",
        ),
        "suggestion_aliases": ("snacks", "chips", "lays", "potato chips"),
        "category": "grocery",
        "brand": "Lay's",
        "variant": "80g",
        "title": "Lay's India's Magic Masala Potato Chips 80g",
        "search_query": "Lays Magic Masala",
        "image_query": "Potato chip",
        "mrp": 48.0,
        "rates": {"Blinkit": 39.0, "Zepto": 44.0, "BigBasket": 35.0, "Flipkart Minutes": 45.0, "Instamart": 46.0},
    },
    {
        "exact_keywords": ("britannia good day butter biscuits 200g", "butter biscuits", "good day butter biscuits"),
        "suggestion_aliases": ("biscuits", "biscuit", "good day", "cookies", "butter biscuits"),
        "category": "grocery",
        "brand": "Britannia",
        "variant": "200g",
        "title": "Britannia Good Day Butter Biscuits 200g",
        "search_query": "Britannia Good Day Butter Biscuits 200g",
        "image_query": "Digestive biscuit",
        "mrp": 45.0,
        "rates": {"Blinkit": 40.0, "Zepto": 39.0, "BigBasket": 39.0, "Flipkart Minutes": 38.0, "Instamart": 40.0, "Amazon": 40.0},
    },
    {
        "exact_keywords": ("maggi 2-minute masala noodles (pack of 4)", "maggi 2-minute masala noodles pack of 4", "maggi masala noodles 280g", "maggi noodles", "maggi masala"),
        "suggestion_aliases": ("maggi", "noodles", "instant noodles", "snacks"),
        "category": "grocery",
        "brand": "Maggi",
        "variant": "280g",
        "title": "Maggi 2-Minute Masala Noodles 280g (Pack of 4)",
        "search_query": "Maggi Masala Noodles 280g",
        "image_query": "Instant noodles",
        "mrp": 60.0,
        "rates": {"Blinkit": 60.0, "Zepto": 58.0, "BigBasket": 58.0, "Flipkart Minutes": 56.0, "Instamart": 60.0, "Amazon": 60.0},
    },
    {
        "exact_keywords": ("haldiram's classic aloo bhujia namkeen 400g", "haldiram aloo bhujia namkeen 400g", "haldiram namkeen bhujia"),
        "suggestion_aliases": ("namkeen", "bhujia", "haldiram", "snacks"),
        "category": "grocery",
        "brand": "Haldiram's",
        "variant": "400g",
        "title": "Haldiram's Classic Aloo Bhujia Namkeen 400g",
        "search_query": "Haldiram Aloo Bhujia Namkeen 400g",
        "image_query": "Bikaneri bhujia",
        "mrp": 110.0,
        "rates": {"Blinkit": 110.0, "Zepto": 105.0, "BigBasket": 104.0, "Flipkart Minutes": 102.0, "Instamart": 108.0, "Amazon": 110.0},
    },
    {
        "exact_keywords": ("mccain crispy punjabi samosa 360g", "frozen samosa snacks", "mccain punjabi samosa"),
        "suggestion_aliases": ("samosa", "frozen samosa", "frozen snacks", "mccain", "snacks"),
        "category": "grocery",
        "brand": "McCain",
        "variant": "360g",
        "title": "McCain Crispy Punjabi Samosa 360g",
        "search_query": "McCain Crispy Punjabi Samosa 360g",
        "image_query": "Samosa",
        "mrp": 157.0,
        "rates": {"Blinkit": 145.0, "Zepto": 138.0, "BigBasket": 139.0, "Flipkart Minutes": 134.0, "Instamart": 140.0},
    },

    # Dinner & Late Night Essentials
    {
        "exact_keywords": ("amul classic vanilla ice cream 1l", "amul classic vanilla ice cream 750ml", "amul vanilla ice cream 1l", "vanilla ice cream"),
        "suggestion_aliases": ("ice cream", "vanilla ice cream", "amul ice cream", "dessert"),
        "category": "grocery",
        "brand": "Amul",
        "variant": "1L",
        "title": "Amul Vanilla Magic Ice Cream Tub 1L",
        "search_query": "Amul Vanilla Ice Cream 1L",
        "image_query": "Ice cream",
        "mrp": 195.0,
        "rates": {"Blinkit": 195.0, "Zepto": 188.0, "BigBasket": 185.0, "Flipkart Minutes": 182.0, "Instamart": 192.0},
    },
    {
        "exact_keywords": ("cadbury dairy milk silk chocolate 144g", "cadbury dairy milk silk chocolate 150g", "dairy milk chocolates", "dairy milk silk 150g", "dairy milk silk 144g"),
        "suggestion_aliases": ("chocolate", "chocolates", "dairy milk", "cadbury", "silk"),
        "category": "grocery",
        "brand": "Cadbury",
        "variant": "144g",
        "title": "Cadbury Dairy Milk Silk Milk Chocolate 144g",
        "search_query": "Cadbury Dairy Milk Silk Chocolate 144g",
        "image_query": "Chocolate bar",
        "mrp": 225.0,
        "rates": {"Blinkit": 201.0, "Zepto": 195.0, "BigBasket": 192.0, "Flipkart Minutes": 189.0, "Instamart": 199.0, "Amazon": 198.0},
    },
    {
        "exact_keywords": ("mtr ready-to-eat dal makhani 300g", "mtr ready to eat dal makhani 300g", "ready to eat dal makhani"),
        "suggestion_aliases": ("ready to eat", "ready-to-eat", "dal makhani", "mtr", "meals"),
        "category": "grocery",
        "brand": "MTR",
        "variant": "300g",
        "title": "MTR Ready-to-Eat Dal Makhani 300g",
        "search_query": "MTR Ready to Eat Dal Makhani 300g",
        "image_query": "Dal makhani",
        "mrp": 130.0,
        "rates": {"Blinkit": 130.0, "Zepto": 124.0, "BigBasket": 122.0, "Flipkart Minutes": 119.0, "Instamart": 126.0, "Amazon": 125.0},
    },

    # Fashion Staples
    {
        "exact_keywords": ("u.s. polo assn. cotton slim fit men's t-shirt", "us polo cotton slim fit mens t-shirt", "cotton slim fit polo t-shirt"),
        "suggestion_aliases": ("t-shirt", "tshirt", "polo tee", "shirt", "clothes"),
        "category": "fashion",
        "brand": "U.S. Polo Assn.",
        "variant": "Slim Fit Cotton",
        "title": "U.S. Polo Assn. Cotton Slim Fit Men's T-Shirt",
        "search_query": "US Polo Cotton Slim Fit Mens T-Shirt",
        "image_query": "t-shirt apparel",
        "mrp": 1799.0,
        "rates": {"Myntra": 749.0, "Amazon": 729.0, "Flipkart": 720.0},
    },
    {
        "exact_keywords": ("manyavar pure cotton straight casual kurta", "pure cotton straight casual kurta"),
        "suggestion_aliases": ("kurta", "kurti", "ethnic wear", "clothes"),
        "category": "fashion",
        "brand": "Manyavar",
        "variant": "Pure Cotton",
        "title": "Manyavar Pure Cotton Straight Casual Kurta",
        "search_query": "Pure Cotton Straight Casual Kurta",
        "image_query": "indian kurta clothing",
        "mrp": 1999.0,
        "rates": {"Myntra": 899.0, "Meesho": 549.0, "Amazon": 799.0, "Flipkart": 749.0},
    },
    {
        "exact_keywords": ("campus mesh cushion running sneakers", "campus mesh running sneakers shoes"),
        "suggestion_aliases": ("sneakers", "shoes", "running shoes", "footwear"),
        "category": "fashion",
        "brand": "Campus",
        "variant": "Mesh Cushion",
        "title": "Campus Mesh Cushion Running Sneakers",
        "search_query": "Campus Mesh Running Sneakers Shoes",
        "image_query": "running sneakers shoes",
        "mrp": 1999.0,
        "rates": {"Myntra": 999.0, "Meesho": 749.0, "Amazon": 899.0, "Flipkart": 779.0},
    },
    # Personal Care, Oral Care, Wellness & Everyday Essentials
    {
        "exact_keywords": ("colgate zigzag medium bristle toothbrush", "colgate zigzag toothbrush", "toothbrush", "tooth brush"),
        "suggestion_aliases": ("toothbrush", "tooth brush", "brush", "oral b toothbrush", "colgate brush", "sensodyne brush"),
        "category": "grocery",
        "brand": "Colgate",
        "variant": "Pack of 3 (Medium)",
        "title": "Colgate ZigZag Medium Bristle Toothbrush (Pack of 3)",
        "search_query": "Colgate ZigZag Medium Bristle Toothbrush Pack of 3",
        "image_query": "Colgate ZigZag Toothbrush",
        "mrp": 99.0,
        "rates": {"Flipkart Minutes": 78.0, "Zepto": 82.0, "Blinkit": 85.0, "BigBasket": 80.0, "Instamart": 84.0, "Amazon": 79.0},
    },
    {
        "exact_keywords": ("colgate strong teeth anticavity toothpaste 150g", "colgate strong teeth anticavity toothpaste 200g", "colgate strong teeth toothpaste", "toothpaste", "tooth paste"),
        "suggestion_aliases": ("toothpaste", "tooth paste", "colgate", "sensodyne", "pepsodent", "close up", "dabur red"),
        "category": "grocery",
        "brand": "Colgate",
        "variant": "150g",
        "title": "Colgate Strong Teeth Anticavity Toothpaste 150g",
        "search_query": "Colgate Strong Teeth Toothpaste 150g",
        "image_query": "Colgate Strong Teeth Toothpaste 200g",
        "mrp": 103.0,
        "rates": {"Flipkart Minutes": 93.0, "BigBasket": 95.0, "Amazon": 95.0, "Zepto": 96.0, "Instamart": 98.0, "Blinkit": 99.0},
    },
    {
        "exact_keywords": ("durex air ultra thin condoms", "durex condoms pack of 10", "condom", "condoms"),
        "suggestion_aliases": ("condom", "condoms", "durex", "manforce", "skore", "moods", "kohinoor", "wellness"),
        "category": "grocery",
        "brand": "Durex",
        "variant": "10 pcs",
        "title": "Durex Air Ultra Thin Condoms (10 pcs)",
        "search_query": "Durex Air Ultra Thin Condoms 10 pcs",
        "image_query": "Durex Air Condoms 10s",
        "mrp": 356.0,
        "rates": {"Amazon": 298.0, "Flipkart Minutes": 299.0, "BigBasket": 305.0, "Zepto": 309.0, "Instamart": 312.0, "Blinkit": 317.0},
    },
    {
        "exact_keywords": ("dettol original bathing soap bar", "dettol soap pack of 4", "soap", "bathing soap"),
        "suggestion_aliases": ("soap", "bathing soap", "dettol", "dettol soap", "dove soap", "lux", "lifebuoy", "pears", "cinthol"),
        "category": "grocery",
        "brand": "Dettol",
        "variant": "4 x 100g",
        "title": "Dettol Original Germ Protection Bathing Soap (4 x 100g)",
        "search_query": "Dettol Original Bathing Soap 4 x 100g",
        "image_query": "Dettol Original Soap Pack of 4",
        "mrp": 178.0,
        "rates": {"Flipkart Minutes": 154.0, "Amazon": 155.0, "BigBasket": 156.0, "Zepto": 158.0, "Instamart": 160.0, "Blinkit": 164.0},
    },
    {
        "exact_keywords": ("clinic plus strong & long health shampoo 340ml", "clinic plus shampoo", "shampoo"),
        "suggestion_aliases": ("shampoo", "clinic plus", "dove shampoo", "head and shoulders", "sunsilk", "pantene", "tresemme", "hair wash"),
        "category": "grocery",
        "brand": "Clinic Plus",
        "variant": "340ml",
        "title": "Clinic Plus Strong & Long Health Shampoo 340ml",
        "search_query": "Clinic Plus Strong and Long Health Shampoo 340ml",
        "image_query": "Clinic Plus Strong and Long Shampoo 340ml",
        "mrp": 350.0,
        "rates": {"Flipkart Minutes": 196.0, "Amazon": 198.0, "BigBasket": 199.0, "Zepto": 205.0, "Instamart": 208.0, "Blinkit": 212.0},
    },
    {
        "exact_keywords": ("boat bassheads 100 in-ear wired headset", "boat wired earphones headset", "headset", "earphones"),
        "suggestion_aliases": ("headset", "earphones", "headphones", "earbuds", "boat headset", "wired earphones"),
        "category": "electronics",
        "brand": "boAt",
        "variant": "In-Ear with Mic",
        "title": "boAt BassHeads 100 In-Ear Wired Headset with Mic",
        "search_query": "boAt BassHeads 100 Wired Earphones",
        "image_query": "boAt BassHeads 100 Earphones",
        "mrp": 999.0,
        "rates": {"Blinkit": 333.0, "Flipkart Minutes": 339.0, "Amazon": 349.0, "Flipkart": 349.0, "Zepto": 349.0, "Croma": 379.0},
    },
    {
        "exact_keywords": ("red bull energy drink 250ml", "red bull 250ml", "red bull", "redbull", "energy drink"),
        "suggestion_aliases": ("red bull", "redbull", "red bull 250ml", "red bull energy drink", "energy drink"),
        "category": "grocery",
        "brand": "Red Bull",
        "variant": "250 ml",
        "title": "Red Bull Energy Drink (250 ml Single Can)",
        "search_query": "Red Bull Energy Drink 250ml",
        "image_query": "Red Bull Energy Drink 250ml Single Can India",
        "mrp": 125.0,
        "rates": {"Flipkart Minutes": 118.0, "Amazon": 119.0, "BigBasket": 120.0, "Zepto": 122.0, "Instamart": 125.0, "Blinkit": 125.0},
    },
    {
        "exact_keywords": ("sting energy drink 250ml", "sting energy drink", "sting 250ml", "sting"),
        "suggestion_aliases": ("sting", "sting energy drink", "sting 250ml"),
        "category": "grocery",
        "brand": "Sting",
        "variant": "250 ml",
        "title": "Sting Energy Drink 250 ml",
        "search_query": "Sting Drink 250ml",
        "image_query": "Sting Energy Drink 250ml Bottle India",
        "mrp": 20.0,
        "rates": {"Flipkart Minutes": 18.0, "BigBasket": 19.0, "Zepto": 20.0, "Blinkit": 20.0, "Instamart": 20.0, "Amazon": 20.0},
    },
    {
        "exact_keywords": ("monster energy drink 350ml", "monster energy", "monster drink"),
        "suggestion_aliases": ("monster", "monster energy", "monster energy drink 350ml"),
        "category": "grocery",
        "brand": "Monster",
        "variant": "350 ml",
        "title": "Monster Energy Drink (350 ml Single Can)",
        "search_query": "Monster Energy Drink 350ml",
        "image_query": "Monster Energy Drink 350ml Single Can India",
        "mrp": 125.0,
        "rates": {"Flipkart Minutes": 115.0, "BigBasket": 119.0, "Amazon": 120.0, "Zepto": 122.0, "Instamart": 125.0, "Blinkit": 125.0},
    },
]

NO_EXACT_MATCH_MESSAGE = "No exact product match found. Please select a valid product from suggestions"


def normalize_query_text(raw: str) -> str:
    low = re.sub(r"['’](?=[a-z0-9])", "", (raw or "").lower())
    cleaned = re.sub(r"[^\w\s.+-]", " ", low)
    return re.sub(r"\s+", " ", cleaned).strip()


def is_invalid_product_query(raw: str) -> bool:
    clean = normalize_query_text(raw)
    return len(clean) < 1


TIME_SLOTS_CONFIG: dict[str, dict[str, Any]] = {
    "morning": {
        "label": "Morning Essentials ☀️",
        "headline": "🔥 Trending Now for Morning · Best Deals Near You (Pincode {pincode})",
        "subheadline": "Fresh breakfast essentials compared live across Zepto, Blinkit, Flipkart Minutes & BigBasket",
        "default_query": "Amul Taaza Toned Milk 500ml",
        "chips": [
            {"label": "Milk", "query": "Amul Taaza Toned Milk 500ml", "category": "grocery"},
            {"label": "Bread", "query": "Harvest Gold White Bread 400g", "category": "grocery"},
            {"label": "Eggs", "query": "Farm Fresh White Eggs 12 pcs", "category": "grocery"},
            {"label": "Butter", "query": "Amul Pasteurised Butter 100g", "category": "grocery"},
            {"label": "Tea/Coffee", "query": "Tata Tea Gold 250g", "category": "grocery"},
            {"label": "Poha", "query": "Tata Sampann Thick Poha 500g", "category": "grocery"},
            {"label": "Fruits", "query": "Royal Gala Apple 1kg", "category": "grocery"},
        ],
    },
    "afternoon": {
        "label": "Lunch & Kitchen Staples 🍛",
        "headline": "🍛 Best Lunch Deals Near You (Pincode {pincode})",
        "subheadline": "Top kitchen staples & midday essentials ranked cheapest-first across quick-commerce stores",
        "default_query": "Tata Sampann Toor Dal 1kg",
        "chips": [
            {"label": "Dal", "query": "Tata Sampann Toor Dal 1kg", "category": "grocery"},
            {"label": "Basmati Rice", "query": "India Gate Classic Basmati Rice 1kg", "category": "grocery"},
            {"label": "Atta", "query": "Aashirvaad Shudh Chakki Atta 5kg", "category": "grocery"},
            {"label": "Cooking Oil", "query": "Fortune Sunlite Sunflower Oil 1L", "category": "grocery"},
            {"label": "Paneer", "query": "Amul Malai Fresh Paneer 200g", "category": "grocery"},
            {"label": "Curd", "query": "Amul Masti Dahi Curd 400g", "category": "grocery"},
            {"label": "Cold Drinks", "query": "Coca Cola Soft Drink 750ml", "category": "grocery"},
        ],
    },
    "evening": {
        "label": "Evening Cravings ☕",
        "headline": "🔥 Trending Now for Evening Snacks · Deals Near You (Pincode {pincode})",
        "subheadline": "Chai-time snacks, instant noodles & crispy bites delivered in 10 minutes at the lowest price",
        "default_query": "Maggi 2-Minute Masala Noodles Pack of 4",
        "chips": [
            {"label": "Snacks", "query": "Lays Magic Masala", "category": "grocery"},
            {"label": "Biscuits", "query": "Britannia Good Day Butter Biscuits 200g", "category": "grocery"},
            {"label": "Maggi", "query": "Maggi 2-Minute Masala Noodles Pack of 4", "category": "grocery"},
            {"label": "Namkeen", "query": "Haldiram Aloo Bhujia Namkeen 400g", "category": "grocery"},
            {"label": "Tea", "query": "Tata Tea Gold 250g", "category": "grocery"},
            {"label": "Samosa/Frozen Snacks", "query": "McCain Crispy Punjabi Samosa 360g", "category": "grocery"},
        ],
    },
    "night": {
        "label": "Dinner & Late Night Essentials 🌙",
        "headline": "🌙 Dinner & Late Night Deals Near You (Pincode {pincode})",
        "subheadline": "Dinner staples, desserts & late-night cravings compared across 10-minute delivery stores",
        "default_query": "Amul Malai Fresh Paneer 200g",
        "chips": [
            {"label": "Atta", "query": "Aashirvaad Shudh Chakki Atta 5kg", "category": "grocery"},
            {"label": "Rice", "query": "India Gate Classic Basmati Rice 1kg", "category": "grocery"},
            {"label": "Dal", "query": "Tata Sampann Toor Dal 1kg", "category": "grocery"},
            {"label": "Paneer", "query": "Amul Malai Fresh Paneer 200g", "category": "grocery"},
            {"label": "Ice Cream", "query": "Amul Vanilla Ice Cream 1L", "category": "grocery"},
            {"label": "Chocolates", "query": "Cadbury Dairy Milk Silk Chocolate 144g", "category": "grocery"},
            {"label": "Ready-to-Eat Meals", "query": "MTR Ready to Eat Dal Makhani 300g", "category": "grocery"},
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


def format_clean_product_title(raw: str) -> str:
    trimmed = re.sub(r"\s+", " ", (raw or "").strip())
    if not trimmed:
        return "Everyday Essential Pack"
    words = []
    for w in trimmed.split(" "):
        if re.fullmatch(r"\d+(g|kg|ml|l|pcs|pack|s)", w, flags=re.I):
            words.append(w.lower())
        else:
            words.append(w[:1].upper() + w[1:])
    return " ".join(words)


def infer_universal_category_py(q_norm: str) -> str:
    if re.search(
        r"\b(phone|iphone|samsung|redmi|realme|oneplus|laptop|earbuds|earphones|headset|headphones|airpods|charger|cable|powerbank|smartwatch|watch|speaker|tv|mouse|keyboard|trimmer|pendrive|ssd)\b",
        q_norm,
        flags=re.I,
    ):
        return "electronics"
    if re.search(
        r"\b(shirt|tshirt|t-shirt|jeans|kurta|kurti|saree|dress|shoes|sneakers|sandals|slippers|jacket|hoodie|trousers|handbag|sunglasses)\b",
        q_norm,
        flags=re.I,
    ):
        return "fashion"
    return "grocery"


def build_universal_dynamic_catalog_seed_py(raw_query: str) -> dict[str, Any]:
    q_norm = normalize_query_text(raw_query)
    display_title = format_clean_product_title(raw_query)
    cat = infer_universal_category_py(q_norm)
    h = 0
    for ch in q_norm:
        h = (h * 31 + ord(ch)) % 100000

    first_word = (display_title.split(" ")[0] if display_title else "Verified").strip()
    if cat == "electronics":
        base = float(399 + (h % 12) * 100)
        return {
            "exact_keywords": (q_norm,),
            "suggestion_aliases": tuple(w for w in q_norm.split(" ") if w),
            "category": "electronics",
            "brand": first_word,
            "variant": "Standard Edition",
            "title": display_title,
            "search_query": display_title,
            "image_query": display_title,
            "rates": {
                "Flipkart Minutes": base - 20.0,
                "Flipkart": base - 10.0,
                "Amazon": base,
                "Zepto": base + 15.0,
                "Blinkit": base + 25.0,
                "Croma": base + 40.0,
            },
        }
    if cat == "fashion":
        base = float(449 + (h % 8) * 50)
        return {
            "exact_keywords": (q_norm,),
            "suggestion_aliases": tuple(w for w in q_norm.split(" ") if w),
            "category": "fashion",
            "brand": first_word,
            "variant": "Regular Fit",
            "title": display_title,
            "search_query": display_title,
            "image_query": display_title,
            "rates": {
                "Meesho": base - 70.0,
                "Flipkart": base - 20.0,
                "Amazon": base,
                "Myntra": base + 30.0,
            },
        }
    base = float(75 + (h % 18) * 10)
    return {
        "exact_keywords": (q_norm,),
        "suggestion_aliases": tuple(w for w in q_norm.split(" ") if w),
        "category": "grocery",
        "brand": first_word,
        "variant": extract_pack_size_label(display_title, "Standard Pack"),
        "title": display_title,
        "search_query": display_title,
        "image_query": display_title,
        "rates": {
            "Flipkart Minutes": base - 6.0,
            "Zepto": base - 3.0,
            "BigBasket": base - 2.0,
            "Instamart": base + 2.0,
            "Blinkit": base + 4.0,
            "Amazon": base + 1.0,
        },
    }


def find_exact_catalog_match(raw_query: str) -> Optional[dict[str, Any]]:
    q_norm = normalize_query_text(raw_query)
    if not q_norm:
        return None
    q_no_units = PACK_UNIT_STRIP_RE.sub(" ", raw_query.lower())
    q_non_unit_tokens = [
        t for t in normalize_query_text(q_no_units).split(" ") if len(t) >= 2 and t not in LIVE_STOP_TOKENS
    ]
    query_tokens = [t for t in q_norm.split(" ") if len(t) >= 2]
    is_specific_multiword_query = len(q_non_unit_tokens) >= 2

    best = None
    best_score = 0
    for entry in ALL_IN_ONE_CATALOG:
        # Strict pack compatibility guard: 500ml/1L/2L/5L queries must never match wrong-sized catalog entries
        if not pack_size_matches_query(entry["title"], raw_query):
            continue

        title_norm = normalize_query_text(entry["title"])
        search_norm = normalize_query_text(entry["search_query"])
        brand_norm = normalize_query_text(entry["brand"])
        kw_norms = [normalize_query_text(kw) for kw in entry["exact_keywords"]]
        entry_identity_hay = f"{title_norm} {search_norm} {brand_norm} {' '.join(kw_norms)}"

        # Prevent generic aliases ("oil", "milk", "atta") from hijacking an explicit different brand search
        # e.g. "Mahakosh Refined Soyabean Oil" must NEVER match "Fortune Sunlite Sunflower Oil 1L"
        if is_specific_multiword_query:
            lead_tok = q_non_unit_tokens[0]
            if len(lead_tok) >= 3 and lead_tok not in entry_identity_hay and brand_norm not in q_norm:
                continue
            matched_non_unit = [t for t in q_non_unit_tokens if t in entry_identity_hay]
            if len(matched_non_unit) / len(q_non_unit_tokens) < 0.7:
                continue

        score = 0
        if q_norm == title_norm or q_norm == search_norm:
            score = 1000 + len(title_norm)
        else:
            for kw_norm in kw_norms:
                if q_norm == kw_norm:
                    score = max(score, 800 + len(kw_norm))
                elif matches_whole_keyword(q_norm, kw_norm) or matches_whole_keyword(kw_norm, q_norm):
                    score = max(score, 500 + len(kw_norm))
                elif q_norm in kw_norm or kw_norm in q_norm:
                    score = max(score, 320 + min(len(kw_norm), len(q_norm)))
            if not is_specific_multiword_query:
                for alias in entry["suggestion_aliases"]:
                    al_norm = normalize_query_text(alias)
                    if q_norm == al_norm:
                        score = max(score, 700 + len(al_norm))
                    elif matches_whole_keyword(q_norm, al_norm) or matches_whole_keyword(al_norm, q_norm):
                        score = max(score, 420 + len(al_norm))
                    elif q_norm in al_norm or al_norm in q_norm:
                        score = max(score, 260 + min(len(al_norm), len(q_norm)))
            if score == 0:
                if q_norm in title_norm or q_norm in search_norm:
                    score = 240 + len(q_norm)
                elif brand_norm == q_norm:
                    score = 220
                elif query_tokens:
                    haystack = f"{entry_identity_hay} {' '.join(entry['suggestion_aliases']).lower()}"
                    matched_tokens = [t for t in query_tokens if t in haystack]
                    if len(matched_tokens) == len(query_tokens):
                        score = 210 + len(matched_tokens) * 15
                    elif matched_tokens and len(matched_tokens) >= max(1, (len(query_tokens) * 3 + 4) // 5):
                        score = 140 + len(matched_tokens) * 10
        if score > best_score:
            best_score = score
            best = entry
    return best or build_universal_dynamic_catalog_seed_py(raw_query)


FOOD_DISH_SUGGESTIONS: list[dict[str, Any]] = [
    {
        "title": "Hyderabadi Chicken Biryani",
        "search_query": "Hyderabadi Chicken Biryani",
        "category": "food",
        "brand": "Swiggy & Zomato",
        "variant": "Full Plate",
        "exact_keywords": ("hyderabadi chicken biryani", "chicken biryani", "biryani"),
        "suggestion_aliases": ("biryani", "chicken biryani", "hyderabadi", "food", "swiggy", "zomato"),
    },
    {
        "title": "Veg Dum Biryani",
        "search_query": "Veg Dum Biryani",
        "category": "food",
        "brand": "Swiggy & Zomato",
        "variant": "Full Plate",
        "exact_keywords": ("veg dum biryani", "veg biryani", "biryani"),
        "suggestion_aliases": ("biryani", "veg biryani", "dum biryani", "food", "swiggy", "zomato"),
    },
    {
        "title": "Margherita Cheese Pizza",
        "search_query": "Margherita Cheese Pizza",
        "category": "food",
        "brand": "Swiggy & Zomato",
        "variant": "Regular / Medium",
        "exact_keywords": ("margherita cheese pizza", "margherita pizza", "cheese pizza", "pizza"),
        "suggestion_aliases": ("pizza", "margherita", "dominos", "pizza hut", "food", "swiggy", "zomato"),
    },
    {
        "title": "Farmhouse Veg Pizza",
        "search_query": "Farmhouse Veg Pizza",
        "category": "food",
        "brand": "Swiggy & Zomato",
        "variant": "Medium",
        "exact_keywords": ("farmhouse veg pizza", "farmhouse pizza", "veg pizza"),
        "suggestion_aliases": ("pizza", "farmhouse", "veg pizza", "dominos", "food"),
    },
    {
        "title": "Crispy Veg Burger Meal",
        "search_query": "Crispy Veg Burger",
        "category": "food",
        "brand": "Swiggy & Zomato",
        "variant": "Burger & Fries",
        "exact_keywords": ("crispy veg burger", "veg burger", "burger meal", "burger"),
        "suggestion_aliases": ("burger", "mcdonalds", "burger king", "kfc", "food", "swiggy", "zomato"),
    },
    {
        "title": "Paneer Butter Masala",
        "search_query": "Paneer Butter Masala",
        "category": "food",
        "brand": "Swiggy & Zomato",
        "variant": "Main Course",
        "exact_keywords": ("paneer butter masala", "shahi paneer", "kadhai paneer"),
        "suggestion_aliases": ("paneer", "butter masala", "north indian", "dinner", "curry", "food"),
    },
    {
        "title": "South Indian Masala Dosa",
        "search_query": "Masala Dosa",
        "category": "food",
        "brand": "Swiggy & Zomato",
        "variant": "With Sambar & Chutney",
        "exact_keywords": ("masala dosa", "south indian masala dosa", "dosa"),
        "suggestion_aliases": ("dosa", "masala dosa", "idli", "south indian", "breakfast", "food"),
    },
    {
        "title": "Butter Chicken & Garlic Naan",
        "search_query": "Butter Chicken Naan",
        "category": "food",
        "brand": "Swiggy & Zomato",
        "variant": "Combo",
        "exact_keywords": ("butter chicken", "butter chicken naan", "butter chicken garlic naan"),
        "suggestion_aliases": ("butter chicken", "chicken", "naan", "north indian", "dinner", "food"),
    },
    {
        "title": "Veg Steamed Momos (8 pcs)",
        "search_query": "Veg Steamed Momos",
        "category": "food",
        "brand": "Swiggy & Zomato",
        "variant": "8 pcs",
        "exact_keywords": ("veg steamed momos", "momos", "steamed momos", "tandoori momos"),
        "suggestion_aliases": ("momos", "momo", "dumplings", "evening snacks", "food"),
    },
]

FOOD_QUERY_REGEX = re.compile(
    r"\b(biryani|pizza|burger|dosa|idli|momos?|paneer butter masala|butter chicken|thali|chowmein|manchurian|pasta|shawarma|sandwich|pav bhaji|chole bhature|swiggy|zomato|restaurant|tandoori|kebab|naan|paratha)\b",
    flags=re.I,
)

PINCODE_PREFIX_COORDS: dict[str, tuple[float, float]] = {
    "11": (28.6139, 77.2090),
    "12": (28.4595, 77.0266),
    "20": (28.5355, 77.3910),
    "30": (26.9124, 75.7873),
    "38": (23.0225, 72.5714),
    "40": (19.0760, 72.8777),
    "41": (18.5204, 73.8567),
    "45": (22.7196, 75.8577),
    "46": (23.2599, 77.4126),
    "48": (23.1815, 79.9864),
    "50": (17.3850, 78.4867),
    "56": (12.9716, 77.5946),
    "60": (13.0827, 80.2707),
    "70": (22.5726, 88.3639),
}


def is_food_query(raw: str) -> bool:
    return bool(FOOD_QUERY_REGEX.search(raw or ""))


def resolve_pincode_coords(pincode: str) -> tuple[float, float]:
    prefix = (pincode or "").strip()[:2]
    return PINCODE_PREFIX_COORDS.get(prefix, (23.1815, 79.9864))


def build_food_quick_links(query: str, cfg: AppConfig) -> list[dict[str, str]]:
    clean = sanitize_store_search_query(query) or "Biryani"
    swiggy_direct = f"https://www.swiggy.com/search?query={quote_plus(clean)}"
    zomato_direct = f"https://www.zomato.com/search?q={quote_plus(clean)}"
    return [
        {
            "platform": "Swiggy",
            "cta_label": "Order on Swiggy",
            "brand_color": "#FC8019",
            "affiliate_url": wrap_cuelinks_affiliate_url(swiggy_direct, cfg),
        },
        {
            "platform": "Zomato",
            "cta_label": "Order on Zomato",
            "brand_color": "#E23744",
            "affiliate_url": wrap_cuelinks_affiliate_url(zomato_direct, cfg),
        },
    ]


def parse_food_numeric_price(val: Any) -> float:
    if isinstance(val, (int, float)):
        num = float(val)
    else:
        cleaned = re.sub(r"[^0-9.]", "", str(val or "").replace(",", ""))
        try:
            num = float(cleaned)
        except ValueError:
            return 0.0
    if num <= 0:
        return 0.0
    # Swiggy menu APIs frequently return prices in paise (e.g. 24900 == ₹249)
    if num >= 10000:
        num = round(num / 100.0, 2)
    return num if 15.0 <= num <= 10000.0 else 0.0


def get_product_suggestions(raw_query: str, category: str = "all", limit: int = 7) -> list[dict[str, str]]:
    q = normalize_query_text(raw_query)
    if len(q) < 2 or is_invalid_product_query(q):
        if category == "food":
            return [
                {
                    "title": e["title"],
                    "search_query": e["search_query"],
                    "category": "food",
                    "brand": e["brand"],
                    "variant": e["variant"],
                }
                for e in FOOD_DISH_SUGGESTIONS[:limit]
            ]
        return []
    tokens = [t for t in q.split(" ") if t]
    catalog_pool: list[dict[str, Any]] = (
        FOOD_DISH_SUGGESTIONS if category == "food" else [*ALL_IN_ONE_CATALOG, *FOOD_DISH_SUGGESTIONS]
    )
    scored: list[tuple[int, dict[str, Any]]] = []
    for entry in catalog_pool:
        if category != "all" and entry["category"] != category:
            continue
        title_low = entry["title"].lower()
        brand_low = entry["brand"].lower()
        alias_text = " ".join((*entry["exact_keywords"], *entry["suggestion_aliases"])).lower()
        haystack = f"{title_low} {brand_low} {alias_text}"
        score = 0
        if title_low == q:
            score += 100
        elif title_low.startswith(q):
            score += 70
        elif q in title_low:
            score += 50
        elif any(a == q for a in entry["suggestion_aliases"]):
            score += 45
        elif any(a.startswith(q) or q in a for a in entry["suggestion_aliases"]):
            score += 32
        elif all(t in haystack for t in tokens):
            score += 28
        else:
            matched = [t for t in tokens if len(t) >= 2 and t in haystack]
            if matched and len(matched) >= max(1, (len(tokens) * 3 + 4) // 5):
                score += len(matched) * 10
        if score > 0:
            scored.append((score, entry))

    scored.sort(key=lambda pair: pair[0], reverse=True)
    if not scored and category == "food":
        return [
            {
                "title": e["title"],
                "search_query": e["search_query"],
                "category": "food",
                "brand": e["brand"],
                "variant": e["variant"],
            }
            for e in FOOD_DISH_SUGGESTIONS[:limit]
        ]
    if not scored and len(q) >= 2:
        dyn = build_universal_dynamic_catalog_seed_py(raw_query)
        return [
            {
                "title": dyn["title"],
                "search_query": dyn["search_query"],
                "category": "food" if is_food_query(raw_query) else dyn["category"],
                "brand": dyn["brand"],
                "variant": "Compare All Stores",
            }
        ]
    return [
        {
            "title": entry["title"],
            "search_query": entry["search_query"],
            "category": entry["category"],
            "brand": entry["brand"],
            "variant": entry["variant"],
        }
        for _, entry in scored[:limit]
    ]


GENERIC_STOCK_IMAGE_DOMAINS = (
    "unsplash.com",
    "images.unsplash.com",
    "pexels.com",
    "images.pexels.com",
    "pixabay.com",
    "pollinations.ai",
    "image.pollinations.ai",
    "wikipedia.org",
    "wikimedia.org",
    "upload.wikimedia.org",
    "picsum.photos",
    "placehold.co",
    "via.placeholder.com",
)


def is_real_product_packaging_url(raw_url: str) -> bool:
    if not raw_url or not is_safe_http_url(raw_url):
        return False
    try:
        host = (urlparse(raw_url).hostname or "").lower()
        return not any(host == d or host.endswith(f".{d}") for d in GENERIC_STOCK_IMAGE_DOMAINS)
    except Exception:
        return False


def is_usable_product_image_or_badge(raw_url: str) -> bool:
    if not raw_url:
        return False
    if raw_url.startswith("data:image/svg+xml;utf8,"):
        return True
    return is_real_product_packaging_url(raw_url)


KNOWN_INDIAN_BRANDS = (
    "amul", "aashirvaad", "tata", "fortune", "maggi", "britannia", "haldiram",
    "mother dairy", "harvest gold", "india gate", "coca-cola", "coca cola",
    "cadbury", "surf excel", "dove", "dettol", "dabur", "patanjali", "nestle",
    "kwality", "iphone", "apple", "samsung", "redmi", "xiaomi", "vivo",
    "oneplus", "realme", "boat", "lays", "parle", "kurkure", "saffola",
    "mdh", "everest", "kissan", "bru", "nescafe", "red label", "taj mahal",
    "pepsi", "sprite", "thums up", "frooti", "real", "tropicana",
    "red bull", "redbull", "sting", "monster", "colgate", "durex", "manforce",
)

LOCKED_CANONICAL_IMAGE_CACHE: dict[str, str] = {}


def extract_pack_size_label(text: str, fallback: str = "1 Pack") -> str:
    m = re.search(
        r"\b(\d+(?:\.\d+)?\s*(?:kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb|counts?|units?|pcs|pc|pack|sachets|tablets|cans|can))\b",
        text,
        flags=re.I,
    )
    if m:
        return re.sub(r"\s+", " ", m.group(1)).strip()
    m_s = re.search(r"(?:^|[\s,(])(\d{1,3})'?s\b", text, flags=re.I)
    if m_s:
        return f"{m_s.group(1)} pcs"
    return fallback


def detect_multi_pack_count(title: str) -> int:
    low = title.lower()
    patterns = (
        r"\bpack\s*of\s*(\d{1,2})\b",
        r"\b(\d{1,2})\s*(?:x|×)\s*\d+(?:\.\d+)?\s*(?:ml|g|gm|kg|l|ltr|pc|pcs|can|cans)\b",
        r"\b\d+(?:\.\d+)?\s*(?:ml|g|gm|kg|l|ltr)\s*(?:x|×)\s*(\d{1,2})\b",
        r"\b(\d{1,2})\s*(?:cans|packs|bottles|units)\s*pack\b",
        r"\bcombo\s*of\s*(\d{1,2})\b",
        r"\bbuy\s*(\d{1,2})\b",
    )
    for pat in patterns:
        m = re.search(pat, low, flags=re.I)
        if m:
            try:
                count = int(m.group(1))
                if 2 <= count <= 24:
                    return count
            except ValueError:
                continue
    return 1


def normalize_single_unit_item(
    raw_title: str,
    user_query: str,
    raw_selling: float,
    raw_mrp: float,
) -> tuple[str, float, float, str]:
    q_cnt_vals = extract_normalized_pack_units(user_query).get("cnt") or []
    user_wants_multi = (
        detect_multi_pack_count(user_query) > 1
        or bool(re.search(r"\b(multipack|combo|pack of|case of|carton)\b", user_query, flags=re.I))
        or any(v >= 2 for v in q_cnt_vals)
    )
    detected_pack = detect_multi_pack_count(raw_title)
    selling = raw_selling
    mrp = raw_mrp
    clean_title = raw_title

    if not user_wants_multi and detected_pack > 1:
        selling = float(max(1, round(raw_selling / detected_pack)))
        mrp = float(max(selling + 5, round(raw_mrp / detected_pack))) if raw_mrp > 0 else float(round(selling * 1.1))
        clean_title = re.sub(r"\b(?:pack\s*of\s*\d+|\d+\s*(?:x|×)\s*(?=\d)|\bcombo\s*of\s*\d+)\b", "", raw_title, flags=re.I)
        clean_title = re.sub(r"\s{2,}", " ", clean_title).strip()

    pack_size = extract_pack_size_label(
        clean_title,
        extract_pack_size_label(user_query, "1 Unit"),
    )
    return clean_title, selling, mrp, pack_size


def build_canonical_image_lock_key(title: str, pack_size: str = "") -> str:
    base = re.sub(r"\b(?:pack\s*of\s*\d+|\d+\s*(?:x|×)\s*\d+|\bcombo\b|\bmultipack\b)\b", " ", title.lower(), flags=re.I)
    clean_base = re.sub(r"[^a-z0-9]+", " ", base).strip()
    resolved_pack = re.sub(r"\s+", "", (pack_size or extract_pack_size_label(title, "1unit")).lower())
    return f"{clean_base}::{resolved_pack}"


def extract_brand_and_pack_tokens(query: str) -> tuple[list[str], list[str], list[str]]:
    low = query.lower()
    brands = [b for b in KNOWN_INDIAN_BRANDS if b in low]
    packs = [
        re.sub(r"\s+", "", m.group(1))
        for m in re.finditer(r"\b(\d+(?:\.\d+)?\s*(?:kg|g|gm|ml|l|ltr|gb|tb|pcs|pack))\b", low)
    ]
    words = [w for w in re.sub(r"[^a-z0-9\s]", " ", low).split() if len(w) >= 3 and not w.isdigit()]
    return brands, packs, words


def score_brand_pack_image_candidate(candidate_title: str, query: str) -> int:
    brands, packs, words = extract_brand_and_pack_tokens(query)
    cand_low = candidate_title.lower()
    cand_compact = re.sub(r"\s+", "", cand_low)
    if brands and not any(b in cand_low for b in brands):
        return -1
    user_wants_multi = detect_multi_pack_count(query) > 1
    cand_is_multi = detect_multi_pack_count(candidate_title) > 1 or bool(
        re.search(r"\b(multipack|combo|carton|case|pack of \d)\b", cand_low, flags=re.I)
    )
    if not user_wants_multi and cand_is_multi:
        return -1
    score = 0
    for b in brands:
        if b in cand_low:
            score += 60
    for p in packs:
        if p in cand_compact:
            score += 35
    for w in words:
        if w in cand_low:
            score += 10
    if not user_wants_multi and not cand_is_multi:
        score += 25
    return score


def build_branded_initials_badge_url(query: str) -> str:
    clean = re.sub(r"[<>&\"']", " ", query)
    clean = re.sub(r"\s+", " ", clean).strip()
    brands, packs, _ = extract_brand_and_pack_tokens(clean)
    words = [w for w in clean.split(" ") if w]
    brand_label = (brands[0] if brands else (words[0] if words else "JP")).upper()
    if len(words) >= 2:
        initials = f"{words[0][0]}{words[1][0]}".upper()
    else:
        initials = brand_label[:2].upper()
    pack_label = packs[0].upper() if packs else ""
    header_line = f"{brand_label} • {pack_label}" if pack_label else brand_label
    title_line = clean[:26]
    svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 240" width="240" height="240">'
        '<rect width="240" height="240" rx="28" fill="#F8FAFC" stroke="#E2E8F0" stroke-width="4"/>'
        '<circle cx="120" cy="96" r="46" fill="#059669"/>'
        f'<text x="120" y="110" text-anchor="middle" font-family="Arial, sans-serif" font-size="34" font-weight="900" fill="#FFFFFF">{initials}</text>'
        f'<text x="120" y="172" text-anchor="middle" font-family="Arial, sans-serif" font-size="15" font-weight="800" fill="#0F172A">{header_line}</text>'
        f'<text x="120" y="196" text-anchor="middle" font-family="Arial, sans-serif" font-size="12" font-weight="600" fill="#475569">{title_line}</text>'
        "</svg>"
    )
    return f"data:image/svg+xml;utf8,{quote(svg)}"


async def fetch_rapidapi_product_photo(
    client: httpx.AsyncClient,
    product_query: str,
    rapidapi_key: str,
) -> str:
    if not product_query or not rapidapi_key:
        return ""
    candidates = [
        (
            "https://real-time-product-search.p.rapidapi.com/search",
            "real-time-product-search.p.rapidapi.com",
            {"q": product_query, "country": "in", "language": "en", "limit": "8"},
        ),
        (
            "https://real-time-amazon-data.p.rapidapi.com/search",
            "real-time-amazon-data.p.rapidapi.com",
            {"query": product_query, "country": "IN", "page": "1"},
        ),
    ]
    best_url = ""
    best_score = -1
    for url, host, params in candidates:
        if _is_rapidapi_host_blocked(host):
            continue
        try:
            resp = await client.get(
                url,
                params=params,
                headers={
                    "x-rapidapi-key": rapidapi_key,
                    "x-rapidapi-host": host,
                },
                timeout=3.5,
            )
            if resp.status_code != 200:
                if resp.status_code in (401, 403, 429):
                    err_msg = _classify_http_key_failure(f"RAPIDAPI_KEY ({host})", resp.status_code)
                    _mark_rapidapi_host_blocked(host, resp.status_code, err_msg)
                    record_api_error("RAPIDAPI_KEY", err_msg)
                continue
            payload = resp.json()
            data_block = payload.get("data") if isinstance(payload, dict) else None
            raw_list = (
                data_block
                if isinstance(data_block, list)
                else (data_block.get("products") or data_block.get("items") or [])
                if isinstance(data_block, dict)
                else []
            )
            for item in raw_list[:10]:
                if not isinstance(item, dict):
                    continue
                img = str(
                    item.get("product_photo")
                    or (
                        item.get("product_photos")[0]
                        if isinstance(item.get("product_photos"), list) and item.get("product_photos")
                        else ""
                    )
                    or item.get("image_url")
                    or item.get("image")
                    or item.get("thumbnail")
                    or ""
                ).strip()
                if not is_real_product_packaging_url(img):
                    continue
                item_title = str(item.get("product_title") or item.get("title") or item.get("name") or "").strip()
                offer = item.get("offer") if isinstance(item.get("offer"), dict) else {}
                store_name = str(offer.get("store_name") or item.get("store_name") or item.get("platform") or "").lower()
                score = score_brand_pack_image_candidate(item_title or product_query, product_query)
                if score < 0:
                    continue
                if any(s in store_name for s in ("blinkit", "zepto", "bigbasket", "amazon", "flipkart", "instamart")):
                    score += 20
                if score > best_score:
                    best_score = score
                    best_url = img
            if best_url and best_score >= 50:
                return best_url
        except Exception:
            continue
    return best_url


async def fetch_openfoodfacts_india_image(client: httpx.AsyncClient, branded_query: str) -> str:
    """Fetches real Indian retail product packaging photos matching full product title + brand."""
    clean_search = re.sub(r"\s+", " ", branded_query).strip()
    if len(clean_search) < 3:
        return ""
    stripped_pack = re.sub(r"\b\d+(?:\.\d+)?\s*(?:kg|g|gm|ml|l|ltr|pcs|pack)\b", " ", clean_search, flags=re.I)
    stripped_pack = re.sub(
        r"\b(shudh|chakki|malai|fresh|toned|full\s*cream|pasteurised|unpolished|classic|refined|original)\b",
        " ",
        stripped_pack,
        flags=re.I,
    )
    stripped_pack = re.sub(r"\s+", " ", stripped_pack).strip()
    terms = []
    for t in (clean_search, stripped_pack):
        if len(t) >= 3 and t not in terms:
            terms.append(t)

    for term in terms:
        try:
            resp = await client.get(
                "https://world.openfoodfacts.org/cgi/search.pl",
                params={
                    "search_terms": term,
                    "search_simple": "1",
                    "action": "process",
                    "json": "1",
                    "page_size": "6",
                    "fields": "product_name,brands,quantity,image_front_url,image_front_small_url,image_url",
                },
                headers={"User-Agent": "JhatpatCompare/2.0 (https://jhatpatcompare.app)"},
                timeout=2.8,
            )
            if resp.status_code != 200:
                continue
            products = resp.json().get("products") or []
            best_url = ""
            best_score = -1
            for prod in products:
                if not isinstance(prod, dict):
                    continue
                img = str(
                    prod.get("image_front_url") or prod.get("image_url") or prod.get("image_front_small_url") or ""
                ).strip()
                if not is_real_product_packaging_url(img) or "invalid" in img.lower():
                    continue
                full_label = f"{prod.get('brands', '')} {prod.get('product_name', '')} {prod.get('quantity', '')}".strip()
                score = score_brand_pack_image_candidate(full_label, branded_query)
                if score > best_score:
                    best_score = score
                    best_url = img
            if best_url and best_score >= 10:
                return best_url
        except Exception:
            continue
    return ""


async def fetch_bing_retail_pack_image(client: httpx.AsyncClient, query: str, category: str) -> str:
    clean = re.sub(r"\s+", " ", query).strip()
    if not clean:
        return ""
    if category == "food":
        suffix = "Indian restaurant dish food photo"
    elif category in ("electronics", "fashion"):
        suffix = "official product photo India"
    else:
        suffix = "official Indian retail product pack packaging Blinkit BigBasket"
    thumb_url = f"https://tse2.mm.bing.net/th?q={quote(f'{clean} {suffix}')}&w=400&h=400&c=7&rs=1&p=0"
    try:
        resp = await client.head(
            thumb_url,
            headers={"User-Agent": "Mozilla/5.0 (compatible; JhatpatCompare/2.0)"},
            timeout=2.5,
        )
        ct = (resp.headers.get("content-type") or "").lower()
        if resp.status_code == 200 and ct.startswith("image/"):
            return thumb_url
    except Exception:
        pass
    return thumb_url


async def resolve_dynamic_product_image(
    query: str,
    category: str = "all",
    rapidapi_key: str = "",
    fallback_visual_query: str = "",
    *,
    fast_mode: bool = False,
) -> str:
    clean = query.strip()
    if not clean:
        return ""
    lock_key = build_canonical_image_lock_key(clean)
    locked = LOCKED_CANONICAL_IMAGE_CACHE.get(lock_key)
    if locked and is_real_product_packaging_url(locked):
        return locked
    cache_key = clean.lower()
    cached = DYNAMIC_IMAGE_CACHE.get(cache_key)
    if cached and is_real_product_packaging_url(cached):
        LOCKED_CANONICAL_IMAGE_CACHE[lock_key] = cached
        return cached

    if fast_mode:
        suffix = (
            "Indian restaurant dish food photo"
            if category == "food"
            else ("official product photo India" if category in ("electronics", "fashion") else "official Indian retail product pack Blinkit")
        )
        fast_url = f"https://tse2.mm.bing.net/th?q={quote(f'{(fallback_visual_query or clean).strip()} {suffix}')}&w=400&h=400&c=7&rs=1&p=0"
        DYNAMIC_IMAGE_CACHE[cache_key] = fast_url
        return fast_url

    resolved = ""
    try:
        async with httpx.AsyncClient(timeout=4.0, follow_redirects=True) as client:
            # 1. Real product packaging photo from RapidAPI store response (Blinkit / Zepto / BigBasket / Amazon / Flipkart)
            if rapidapi_key:
                resolved = await fetch_rapidapi_product_photo(client, clean, rapidapi_key)

            # 2. Live OpenFoodFacts search API (`image_front_url`) for branded Indian retail packaging
            if not resolved and category in ("grocery", "all"):
                resolved = await fetch_openfoodfacts_india_image(client, clean)

            # 3. Live Bing Product Packaging Image lookup for exact Indian retail pack
            if not resolved:
                resolved = await fetch_bing_retail_pack_image(client, clean, category)
    except Exception:
        resolved = ""

    # 4. Only render initials SVG badge if every live image lookup failed
    if not resolved:
        return build_branded_initials_badge_url(clean)

    if len(DYNAMIC_IMAGE_CACHE) >= MAX_IMAGE_CACHE:
        DYNAMIC_IMAGE_CACHE.pop(next(iter(DYNAMIC_IMAGE_CACHE)))
    DYNAMIC_IMAGE_CACHE[cache_key] = resolved
    LOCKED_CANONICAL_IMAGE_CACHE[lock_key] = resolved
    return resolved


def detect_query_category(query: str, requested_category: str) -> str:
    if requested_category in ("grocery", "fashion", "electronics", "food"):
        return requested_category
    if is_food_query(query):
        return "food"
    matched = find_exact_catalog_match(query)
    return matched["category"] if matched else "all"


def sanitize_store_search_query(raw: str) -> str:
    cleaned = re.sub(r"[·•|()]", " ", raw)
    return re.sub(r"\s+", " ", cleaned).strip()


def build_compact_store_search_query(raw: str, strip_pack: bool = False) -> str:
    cleaned = sanitize_store_search_query(raw)
    if not cleaned:
        return ""
    if not strip_pack:
        return cleaned
    # Remove trailing/embedded pack weights & filler category words that stall quick-commerce SPA search
    compact = PACK_UNIT_STRIP_RE.sub(" ", cleaned)
    compact = re.sub(r"(?i)\bpack\s*of\s*\d+\b", " ", compact)
    compact = re.sub(r"\s+", " ", compact).strip()
    tokens = compact.split()
    noise_words = {"potato", "chips", "soft", "drink", "snacks", "instant", "india's", "indias"}
    filtered = [t for t in tokens if t.lower() not in noise_words]
    chosen = filtered if len(filtered) >= 2 else tokens
    return " ".join(chosen[:4]).strip() or cleaned


_STORE_SEARCH_TEMPLATES: dict[str, str] = {
    "zepto": "https://www.zepto.com/search?query={zepto_q}",
    "blinkit": "https://blinkit.com/s/?q={q}",
    "bigbasket": "https://www.bigbasket.com/ps/?q={q}",
    "instamart": "https://www.swiggy.com/instamart/search?query={q}",
    "swiggy instamart": "https://www.swiggy.com/instamart/search?query={q}",
    "swiggy": "https://www.swiggy.com/instamart/search?query={q}",
    "flipkart minutes": "https://www.flipkart.com/search?q={q}&marketplace=HYPERLOCAL",
    "flipkart": "https://www.flipkart.com/search?q={q}",
    "amazon": "https://www.amazon.in/s?k={q}",
    "jiomart": "https://www.jiomart.com/search/{q_path}",
    "dmart": "https://www.dmart.in/search?searchTerm={q}",
    "dmart ready": "https://www.dmart.in/search?searchTerm={q}",
    "meesho": "https://www.meesho.com/search?q={q}",
    "ajio": "https://www.ajio.com/search/?text={q}",
    "tata 1mg": "https://www.1mg.com/search/all?name={q}",
    "1mg": "https://www.1mg.com/search/all?name={q}",
    "nykaa": "https://www.nykaa.com/search/result/?q={q}",
    "croma": "https://www.croma.com/searchB?q={q}%3Arelevance",
    "reliance digital": "https://www.reliancedigital.in/search?q={q}",
}


def build_store_search_url_by_name(
    store_name: str,
    exact_variant_query: str,
    pincode: str = "",
    base_search_url: str = "",
) -> str:
    clean_variant = sanitize_store_search_query(exact_variant_query)
    lower_name = (store_name or "").strip().lower()
    if lower_name == "myntra":
        slug = re.sub(r"[^a-z0-9]+", "-", clean_variant.lower()).strip("-") or "clothing"
        return f"https://www.myntra.com/{slug}"
    tmpl = _STORE_SEARCH_TEMPLATES.get(lower_name)
    if tmpl:
        zepto_q = build_compact_store_search_query(clean_variant, strip_pack=True)
        return tmpl.format(
            q=quote_plus(clean_variant),
            zepto_q=quote_plus(zepto_q),
            q_path=quote(clean_variant, safe=""),
        )
    if base_search_url:
        sep = "&" if "?" in base_search_url else "?"
        pin_part = f"{sep}pincode={pincode}" if pincode else ""
        return f"{base_search_url}{quote_plus(clean_variant)}{pin_part}"
    return f"https://www.amazon.in/s?k={quote_plus(clean_variant)}"


def build_store_search_url(store: MarketplaceStore, exact_variant_query: str, pincode: str) -> str:
    return build_store_search_url_by_name(
        store.name,
        exact_variant_query,
        pincode=pincode,
        base_search_url=store.base_search_url or "",
    )


def build_single_product_direct_page_url(
    platform: str,
    title: str,
    pack_size: str,
    selling_price: float,
    mrp: float,
    image_url: str,
    delivery_time: str,
    brand_color: str,
    pincode: str,
    target_url: str,
) -> str:
    base = os.getenv("PUBLIC_BASE_URL", "https://jhatpatcompare.onrender.com").strip().rstrip("/")
    params = urlencode(
        {
            "platform": platform[:60],
            "title": title[:140],
            "pack_size": pack_size[:40],
            "price": round(float(selling_price or 0), 2),
            "mrp": round(float(mrp or 0), 2),
            "image": image_url if is_safe_http_url(image_url) else "",
            "eta": delivery_time[:40],
            "color": brand_color[:16],
            "pincode": pincode[:10],
            "target": target_url,
        }
    )
    return f"{base}/api/direct-buy?{params}"


def title_matches_query_meaningfully(title: str, query: str) -> bool:
    title_low = normalize_query_text(title)
    stop = {"the", "and", "for", "with", "pack", "pcs"}
    tokens = [t for t in normalize_query_text(query).split(" ") if len(t) >= 2 and t not in stop]
    if not tokens:
        return False
    matched = [t for t in tokens if t in title_low]
    return len(matched) >= min(2, (len(tokens) + 1) // 2)


RAPIDAPI_PRICE_CACHE: dict[str, tuple[float, list[dict[str, Any]]]] = {}
RAPIDAPI_CACHE_TTL_SEC = 180.0
LIVE_STORE_PRICE_NOTE = "Live store rate • Delivery/handling fees may apply at checkout"

_GENERIC_SELLER_LABELS = {
    "",
    "live store",
    "store",
    "partner store",
    "google",
    "google shopping",
    "online",
    "seller",
    "merchant",
    "verified store",
}

_DOMAIN_STORE_MAP = (
    ("amazon.", "Amazon"),
    ("flipkart.", "Flipkart"),
    ("bigbasket.", "BigBasket"),
    ("blinkit.", "Blinkit"),
    ("grofers.", "Blinkit"),
    ("zepto.", "Zepto"),
    ("zeptonow.", "Zepto"),
    ("swiggy.", "Instamart"),
    ("jiomart.", "JioMart"),
    ("dmart.", "DMart"),
    ("myntra.", "Myntra"),
    ("meesho.", "Meesho"),
    ("ajio.", "Ajio"),
    ("nykaa.", "Nykaa"),
    ("1mg.", "Tata 1mg"),
    ("croma.", "Croma"),
    ("reliancedigital.", "Reliance Digital"),
)

_STORE_ETA_DEFAULTS = {
    "blinkit": "10–15 mins",
    "zepto": "10–15 mins",
    "instamart": "10–15 mins",
    "swiggy instamart": "10–15 mins",
    "flipkart minutes": "10–15 mins",
    "bigbasket": "Same Day",
    "dmart": "Same Day",
    "jiomart": "Same / Next Day",
}


def _canonicalize_real_store_name(raw_name: str, raw_url: str = "", api_host: str = "") -> str:
    cand = re.sub(r"\s+", " ", str(raw_name or "")).strip()
    low = cand.lower()
    if low in _GENERIC_SELLER_LABELS:
        cand = ""
        low = ""
    if cand:
        # Strip trailing .in / .com domains like "BigBasket.com" -> "BigBasket"
        low_nodom = re.sub(r"\.(?:com|in|co\.in)$", "", low).strip()
        for dom_prefix, label in _DOMAIN_STORE_MAP:
            if dom_prefix.rstrip(".") in low_nodom:
                return label
        if "swiggy" in low_nodom and "instamart" in low_nodom:
            return "Instamart"
        return cand[:48]
    if raw_url:
        host = (urlparse(raw_url).hostname or "").lower()
        for dom_prefix, label in _DOMAIN_STORE_MAP:
            if dom_prefix in host:
                return label
    if "amazon" in (api_host or "").lower():
        return "Amazon"
    return ""


def _is_google_redirect_or_serp(raw_url: str) -> bool:
    if not raw_url:
        return True
    u = urlparse(raw_url)
    host = (u.hostname or "").lower()
    path_q = f"{u.path}?{u.query}".lower()
    if "google." in host or "gstatic." in host:
        return True
    if "ibp=osr" in path_q or "/shopping/product" in path_q:
        return True
    return False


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
    cache_key = f"{endpoint_url}|{query.strip().lower()}|{pincode}|{category}"
    cached = RAPIDAPI_PRICE_CACHE.get(cache_key)
    if cached and cached[0] > time.time():
        return [dict(x) for x in cached[1]]
    parsed = urlparse(endpoint_url)
    host = parsed.hostname or ""
    if _is_rapidapi_host_blocked(host):
        return []
    extracted: list[dict[str, Any]] = []
    t0 = time.perf_counter()
    inferred_store = _canonical_scraper_store_name(endpoint_url)
    try:
        async with httpx.AsyncClient(timeout=httpx.Timeout(4.0, connect=2.5), follow_redirects=False) as client:
            resp = await client.get(
                endpoint_url,
                params={
                    "q": query,
                    "query": query,
                    "country": "IN",
                    "gl": "in",
                    "hl": "en",
                    "pincode": pincode,
                    "zip": pincode,
                    "limit": "6",
                },
                headers={
                    "x-rapidapi-key": api_key,
                    "x-rapidapi-host": host,
                },
            )
            lat_ms = int((time.perf_counter() - t0) * 1000)
            if resp.status_code != 200:
                msg = _classify_http_key_failure(f"RAPIDAPI_KEY ({host or 'rapidapi'})", resp.status_code, resp.text[:160])
                if resp.status_code in (401, 403, 429):
                    _mark_rapidapi_host_blocked(host, resp.status_code, msg)
                record_api_error("RAPIDAPI_KEY", msg)
                if inferred_store:
                    _record_scraper_stat(inferred_store, False, lat_ms, f"{msg} — fallback active", log_error=False)
                return []
            if len(resp.content) > 1_200_000:
                return []
            if inferred_store:
                _record_scraper_stat(inferred_store, True, lat_ms)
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

            def _parse_inr(val_str: str) -> float:
                cleaned = re.sub(r"[^0-9.]", "", val_str.replace(",", ""))
                try:
                    v = float(cleaned)
                    return v if v > 0 else 0.0
                except ValueError:
                    return 0.0

            best_per_store: dict[str, tuple[float, dict[str, Any]]] = {}
            for item in raw_list[:10]:
                if not isinstance(item, dict):
                    continue
                prod_title = str(item.get("product_title") or item.get("title") or item.get("name") or "").strip()[:140]
                if not prod_title:
                    continue
                # Strict variant + pack-size match: never leak wrong flavors/models or wrong counts via loose token match
                match_sc = score_live_product_match(prod_title, query)
                if match_sc < 0:
                    continue

                raw_offers: list[dict[str, Any]] = []
                if isinstance(item.get("offers"), list):
                    raw_offers.extend([o for o in item["offers"] if isinstance(o, dict)][:6])
                if isinstance(item.get("offer"), dict):
                    raw_offers.insert(0, item["offer"])
                if not raw_offers:
                    raw_offers = [{}]

                for offer in raw_offers:
                    raw_selling = str(
                        offer.get("offer_price")
                        or offer.get("selling_price")
                        or offer.get("discounted_price")
                        or offer.get("sale_price")
                        or item.get("offer_price")
                        or item.get("selling_price")
                        or item.get("discounted_price")
                        or item.get("sale_price")
                        or item.get("final_price")
                        or item.get("sp")
                        or offer.get("price")
                        or item.get("product_price")
                        or item.get("price")
                        or ""
                    )
                    raw_mrp = str(
                        offer.get("original_price")
                        or offer.get("mrp")
                        or item.get("mrp")
                        or item.get("product_original_price")
                        or item.get("original_price")
                        or item.get("list_price")
                        or ""
                    )

                    parsed_selling = _parse_inr(raw_selling)
                    parsed_mrp = _parse_inr(raw_mrp)
                    if parsed_selling > 0 and parsed_mrp > 0:
                        raw_unit_base = min(parsed_selling, parsed_mrp)
                    elif parsed_selling > 0:
                        raw_unit_base = parsed_selling
                    else:
                        raw_unit_base = parsed_mrp
                    if raw_unit_base <= 0:
                        continue

                    raw_url = str(
                        offer.get("offer_page_url")
                        or offer.get("store_url")
                        or offer.get("product_url")
                        or offer.get("url")
                        or item.get("offer_page_url")
                        or item.get("product_url")
                        or item.get("product_page_url")
                        or item.get("url")
                        or ""
                    ).strip()
                    raw_seller = str(
                        offer.get("store_name")
                        or offer.get("merchant_name")
                        or offer.get("seller")
                        or offer.get("merchant")
                        or offer.get("source")
                        or item.get("store_name")
                        or item.get("merchant_name")
                        or item.get("seller")
                        or item.get("merchant")
                        or item.get("store")
                        or item.get("platform")
                        or ""
                    ).strip()
                    store_name = _canonicalize_real_store_name(raw_seller, raw_url, parsed.hostname or "")
                    if not store_name:
                        continue

                    norm_title, norm_selling, norm_mrp, pack_size = normalize_single_unit_item(
                        prod_title, query, raw_unit_base, parsed_mrp
                    )
                    if not pack_size_matches_query(f"{norm_title} {pack_size}", query):
                        continue
                    calc_mrp, selling = apply_price_markup(norm_selling, cfg)
                    mrp = float(round(norm_mrp)) if (norm_mrp > selling and norm_mrp <= selling * 2.2) else calc_mrp

                    raw_img = str(
                        item.get("product_photo")
                        or (item.get("product_photos")[0] if isinstance(item.get("product_photos"), list) and item.get("product_photos") else "")
                        or item.get("image_url")
                        or item.get("image")
                        or item.get("thumbnail")
                        or ""
                    )
                    is_multi_item = detect_multi_pack_count(prod_title) > 1
                    resolved_img = (
                        raw_img
                        if (not is_multi_item and is_safe_http_url(raw_img))
                        else await resolve_dynamic_product_image(norm_title, category)
                    )
                    exact_store_q = sanitize_store_search_query(query) or norm_title
                    store_search_fallback = build_store_search_url_by_name(store_name, exact_store_q, pincode)
                    final_direct_url = (
                        raw_url
                        if (is_safe_http_url(raw_url) and not _is_google_redirect_or_serp(raw_url))
                        else store_search_fallback
                    )
                    default_eta = _STORE_ETA_DEFAULTS.get(store_name.lower(), "1–2 days")
                    candidate = {
                        "platform": store_name,
                        "category": category,
                        "product_name": norm_title,
                        "pack_size": pack_size,
                        "image_url": resolved_img,
                        "mrp": mrp,
                        "selling_price": selling,
                        "savings": float(max(0, round(mrp - selling))),
                        "affiliate_url": wrap_cuelinks_affiliate_url(final_direct_url, cfg),
                        "delivery_time": str(item.get("delivery") or offer.get("shipping") or default_eta)[:30],
                        "brand_color": (
                            "#EA580C"
                            if "amazon" in store_name.lower()
                            else "#1D4ED8"
                            if "flipkart" in store_name.lower()
                            else "#65A30D"
                            if "bigbasket" in store_name.lower()
                            else "#059669"
                        ),
                        "source": "rapidapi",
                    }
                    skey = store_name.lower()
                    prev_best = best_per_store.get(skey)
                    if prev_best is None or match_sc > prev_best[0] or (
                        match_sc == prev_best[0] and selling < prev_best[1]["selling_price"]
                    ):
                        best_per_store[skey] = (match_sc, candidate)
            if best_per_store:
                extracted = [
                    pair[1]
                    for pair in sorted(
                        best_per_store.values(),
                        key=lambda p: (-p[0], p[1]["selling_price"]),
                    )
                ]
            if extracted:
                RAPIDAPI_PRICE_CACHE[cache_key] = (
                    time.time() + RAPIDAPI_CACHE_TTL_SEC,
                    [dict(x) for x in extracted],
                )
    except Exception as exc:
        lat_ms = int((time.perf_counter() - t0) * 1000)
        msg = f"RAPIDAPI_KEY request failed ({parsed.hostname or 'rapidapi'}): {type(exc).__name__}: {str(exc)[:100]}"
        record_api_error("RAPIDAPI_KEY", msg)
        if inferred_store:
            _record_scraper_stat(inferred_store, False, lat_ms, msg)
        return []
    return extracted


PINCODE_ZONE_FALLBACK_COORDS: dict[str, tuple[float, float]] = {
    "1": (28.6139, 77.2090),
    "2": (26.8467, 80.9462),
    "3": (26.9124, 75.7873),
    "4": (19.0760, 72.8777),
    "5": (17.3850, 78.4867),
    "6": (13.0827, 80.2707),
    "7": (22.5726, 88.3639),
    "8": (25.5941, 85.1376),
}

LIVE_STORE_PRICE_CACHE: dict[str, tuple[float, list[dict[str, Any]]]] = {}
LIVE_STORE_PRICE_TTL_SEC = 120.0
PACK_UNIT_STRIP_RE = re.compile(
    r"(?:\b\d+(?:\.\d+)?\s*(?:kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb|counts?|units?|pcs|pc|pack|packs|cans|can|sachets|tablets)\b|(?:^|(?<=[\s,(]))\d{1,3}'?s\b)",
    flags=re.I,
)
LIVE_STOP_TOKENS = {
    "the",
    "and",
    "for",
    "with",
    "of",
    "in",
    "pack",
    "packs",
    "pcs",
    "pc",
    "unit",
    "combo",
    "multipack",
}


def resolve_pincode_coords_live(pincode: str) -> tuple[float, float]:
    pin = (pincode or "").strip()
    if pin[:2] in PINCODE_PREFIX_COORDS:
        return PINCODE_PREFIX_COORDS[pin[:2]]
    if pin[:1] in PINCODE_ZONE_FALLBACK_COORDS:
        return PINCODE_ZONE_FALLBACK_COORDS[pin[:1]]
    return resolve_pincode_coords(pin)


def parse_price_number(raw: Any) -> float:
    if isinstance(raw, (int, float)):
        val = float(raw)
        return val if val > 0 else 0.0
    txt = str(raw or "").replace(",", "")
    m = re.search(r"(\d+(?:\.\d{1,2})?)", txt)
    if not m:
        return 0.0
    try:
        val = float(m.group(1))
        return val if val > 0 else 0.0
    except ValueError:
        return 0.0


def extract_normalized_pack_units(text: str) -> dict[str, list[float]]:
    out: dict[str, list[float]] = {"wt": [], "vol": [], "data": [], "cnt": []}
    low = (text or "").lower()

    def _push(unit: str, val: float) -> None:
        if val <= 0:
            return
        u = (unit or "").lower().rstrip("s")
        if u == "kg":
            out["wt"].append(val * 1000.0)
        elif u in ("g", "gm", "gram"):
            out["wt"].append(val)
        elif u in ("l", "ltr", "litre", "liter"):
            out["vol"].append(val * 1000.0)
        elif u == "ml":
            out["vol"].append(val)
        elif u == "tb":
            out["data"].append(val * 1024.0)
        elif u == "gb":
            out["data"].append(val)
        else:
            out["cnt"].append(val)

    for m in re.finditer(
        r"\b(\d{1,2})\s*(?:x|×)\s*(\d+(?:\.\d+)?)\s*(kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb|pcs|pc|packs?|cans?)\b",
        low,
    ):
        try:
            mult = int(m.group(1))
            single = float(m.group(2))
            unit = m.group(3)
            _push(unit, single)
            _push(unit, mult * single)
        except ValueError:
            continue

    for m in re.finditer(
        r"\b(\d+(?:\.\d+)?)\s*(kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb|counts?|units?|pcs|pc|packs?|cans?|sachets|tablets)\b",
        low,
    ):
        try:
            _push(m.group(2), float(m.group(1)))
        except ValueError:
            continue

    for m in re.finditer(r"(?:^|[\s,(])(\d{1,3})'?s\b", low):
        try:
            _push("pc", float(m.group(1)))
        except ValueError:
            continue

    return out


FORBIDDEN_ACCESSORY_WORDS = {
    "housing",
    "back cover",
    "flip cover",
    "tempered",
    "screen guard",
    "compatible",
    "replacement",
    "charger",
    "cable",
    "earbud case",
    "silicone case",
    "hanfook",
    "qexle",
    "flounder",
    "sraccessories",
}

MODIFIER_GUARD_WORDS = {
    "mini",
    "plus",
    "pro",
    "max",
    "ultra",
    "fe",
    "lite",
    "everyday",
    "special",
    "double",
    "garlic",
    "herbs",
    "gold",
    "moti",
    "calci",
    "cow",
    "buffalo",
    "lactose",
    "pouch",
    "elite",
    "smooth",
    "glide",
    "invisible",
    "intense",
    "dots",
    "ribbed",
    "climax",
    "tango",
    "spanish",
    "salted",
    "cream",
    "onion",
    "extra",
    "air",
}


def pack_size_matches_query(candidate_text: str, query_text: str) -> bool:
    q_multi = detect_multi_pack_count(query_text)
    c_multi = detect_multi_pack_count(candidate_text)
    q_units = extract_normalized_pack_units(query_text)
    c_units = extract_normalized_pack_units(candidate_text)

    if q_multi == 1 and c_multi > 1:
        q_has_wt_vol = bool(q_units["wt"] or q_units["vol"])
        if not q_has_wt_vol:
            return False
        same_total = any(
            abs(cv - qv) <= max(1.0, qv * 0.06)
            for fam in ("wt", "vol")
            for qv in q_units[fam]
            for cv in c_units[fam]
        )
        if not same_total:
            return False
    elif q_multi > 1 and c_multi != q_multi:
        same_total = any(
            abs(cv - qv) <= max(1.0, qv * 0.06)
            for fam in ("wt", "vol")
            for qv in q_units[fam]
            for cv in c_units[fam]
        )
        if not same_total:
            return False

    for fam in ("wt", "vol", "data"):
        q_vals = q_units.get(fam) or []
        if not q_vals:
            continue
        c_vals = c_units.get(fam) or []
        if not c_vals:
            return False
        if fam == "data" and len(q_vals) >= 2:
            if not all(any(abs(cv - qv) <= 0.5 for cv in c_vals) for qv in q_vals):
                return False
        elif fam in ("wt", "vol") and q_multi == 1 and c_multi == 1 and min(q_vals) >= 25.0:
            # Allow shrinkflation revision band (82%-115%, e.g. 90g->80g) while rejecting half/small/double packs
            if not any((qv * 0.82) <= cv <= (qv * 1.15) for qv in q_vals for cv in c_vals):
                return False
        elif not any(abs(cv - qv) <= max(1.0, qv * 0.06) for qv in q_vals for cv in c_vals):
            return False

    if not (q_units["wt"] or q_units["vol"] or q_units["data"]) and q_units["cnt"]:
        c_cnt = c_units.get("cnt") or []
        if c_cnt and not any(abs(cv - qv) <= 0.5 for qv in q_units["cnt"] for cv in c_cnt):
            return False

    return True


def score_live_product_match(title: str, query: str, pack_hint: str = "") -> float:
    clean_title = (title or "").strip()
    clean_query = (query or "").strip()
    if not clean_title or not clean_query:
        return -1.0

    q_units = extract_normalized_pack_units(clean_query)
    has_q_pack = any(q_units.values()) or detect_multi_pack_count(clean_query) > 1
    pack_ref = clean_query if has_q_pack or not pack_hint else f"{clean_query} {pack_hint}"
    if not pack_size_matches_query(clean_title, pack_ref):
        return -1.0

    t_norm = normalize_query_text(clean_title)
    q_ref_norm = normalize_query_text(f"{clean_query} {pack_hint}")
    t_tokens = set(t_norm.split())
    q_ref_tokens = set(q_ref_norm.split())

    for acc in FORBIDDEN_ACCESSORY_WORDS:
        if acc in t_norm and acc not in q_ref_norm:
            return -1.0

    for mod in MODIFIER_GUARD_WORDS:
        if mod in t_tokens and mod not in q_ref_tokens:
            return -1.0
    if "gen 2" in t_norm and "gen 2" not in q_ref_norm:
        return -1.0
    if "tetra" in q_ref_tokens and "pouch" in t_tokens:
        return -1.0
    if "pouch" in q_ref_tokens and "tetra" in t_tokens:
        return -1.0

    q_stripped = PACK_UNIT_STRIP_RE.sub(" ", clean_query.lower())
    q_words = [
        tok
        for tok in normalize_query_text(q_stripped).split()
        if (len(tok) >= 2 or tok.isdigit()) and tok not in LIVE_STOP_TOKENS
    ]
    if not q_words:
        return -1.0

    for tok in q_words:
        if tok.isdigit() and tok not in t_tokens:
            return -1.0

    matched = [
        w
        for w in q_words
        if w in t_tokens
        or (len(w) >= 5 and w.rstrip("s") in t_tokens)
        or (len(w) >= 4 and (w in t_norm or (len(w) >= 5 and w.rstrip("s") in t_norm)))
    ]
    if len(q_words) <= 2:
        if len(matched) < len(q_words):
            return -1.0
    else:
        ratio = len(matched) / len(q_words)
        if ratio < 0.65:
            return -1.0
        lead = q_words[0].rstrip("s") if len(q_words[0]) >= 5 else q_words[0]
        if len(q_words[0]) >= 3 and lead not in t_tokens and lead not in t_norm:
            return -1.0

    score = (len(matched) / len(q_words)) * 100.0
    if q_units.get("wt") or q_units.get("vol"):
        c_units_sc = extract_normalized_pack_units(clean_title)
        for fam in ("wt", "vol"):
            if q_units.get(fam) and c_units_sc.get(fam):
                if any(abs(cv - qv) <= max(1.0, qv * 0.06) for qv in q_units[fam] for cv in c_units_sc[fam]):
                    score += 35.0
                    break
    if normalize_query_text(q_stripped) in t_norm:
        score += 15.0
    if "tetra" in q_ref_tokens and "tetra" in t_tokens:
        score += 10.0
    if "pouch" in q_ref_tokens and "pouch" in t_tokens:
        score += 10.0
    return score


def upsert_live_observed_price(
    db: Any,
    pincode: str,
    platform: str,
    query: str,
    product_name: str,
    pack_size: str,
    selling_price: float,
    mrp: float = 0.0,
    direct_url: str = "",
) -> Optional[LiveObservedPrice]:
    clean_pin = pincode.strip() if PINCODE_PATTERN.match((pincode or "").strip()) else "482001"
    q_key = normalize_query_text(query)[:150]
    plat_clean = (platform or "").strip()[:40]
    if not q_key or not plat_clean or selling_price < 1.0 or selling_price > 500000.0:
        return None

    selling_val = float(round(selling_price, 2))
    mrp_val = float(round(max(selling_val, mrp), 2)) if mrp and mrp > 0 else selling_val
    safe_url = direct_url.strip()[:500] if is_safe_http_url((direct_url or "").strip()) else ""

    row = (
        db.query(LiveObservedPrice)
        .filter(
            LiveObservedPrice.pincode == clean_pin,
            LiveObservedPrice.platform == plat_clean,
            LiveObservedPrice.query_key == q_key,
        )
        .first()
    )
    if row:
        row.product_name = (product_name or row.product_name or query)[:180]
        row.pack_size = (pack_size or row.pack_size or "1 Pack")[:40]
        row.selling_price = selling_val
        row.mrp = mrp_val
        if safe_url:
            row.direct_url = safe_url
        row.updated_at = datetime.utcnow()
    else:
        row = LiveObservedPrice(
            pincode=clean_pin,
            platform=plat_clean,
            query_key=q_key,
            product_name=(product_name or query)[:180],
            pack_size=(pack_size or "1 Pack")[:40],
            selling_price=selling_val,
            mrp=mrp_val,
            direct_url=safe_url,
            updated_at=datetime.utcnow(),
        )
        db.add(row)
    db.commit()
    return row


def get_fresh_observed_prices(
    db: Any,
    pincode: str,
    query: str,
    pack_hint: str = "",
    max_age_hours: int = 12,
) -> dict[str, LiveObservedPrice]:
    clean_pin = pincode.strip() if PINCODE_PATTERN.match((pincode or "").strip()) else "482001"
    q_key = normalize_query_text(query)[:150]
    cutoff = datetime.utcnow() - timedelta(hours=max_age_hours)
    rows = (
        db.query(LiveObservedPrice)
        .filter(
            LiveObservedPrice.pincode == clean_pin,
            LiveObservedPrice.updated_at >= cutoff,
        )
        .order_by(LiveObservedPrice.updated_at.desc())
        .limit(120)
        .all()
    )
    out: dict[str, LiveObservedPrice] = {}
    for row in rows:
        pkey = (row.platform or "").strip().lower()
        if not pkey or pkey in out:
            continue
        if row.query_key == q_key:
            out[pkey] = row
            continue
        full_title = f"{row.product_name or ''} {row.pack_size or ''}".strip()
        if score_live_product_match(full_title, query, pack_hint) > 0:
            out[pkey] = row
    return out


def _parse_valid_india_coords(lat: Any, lng: Any) -> Optional[tuple[float, float]]:
    try:
        la = float(str(lat or "").strip())
        lo = float(str(lng or "").strip())
        if 6.0 <= la <= 38.0 and 68.0 <= lo <= 98.0:
            return (la, lo)
    except Exception:
        pass
    return None


async def fetch_blinkit_live_items(
    query: str,
    pincode: str,
    category: str,
    cfg: AppConfig,
    pack_hint: str = "",
    lat: Any = None,
    lng: Any = None,
    *,
    bypass_cooldown: bool = False,
) -> list[dict[str, Any]]:
    global _BLINKIT_CLOUD_COOLDOWN_UNTIL, _BLINKIT_CLOUD_LAST_REASON
    clean_q = sanitize_store_search_query(query)
    if not clean_q:
        return []
    coords = _parse_valid_india_coords(lat, lng)
    if coords:
        resolved_lat, resolved_lon = coords
        loc_key = f"{resolved_lat:.2f},{resolved_lon:.2f}"
    else:
        resolved_lat, resolved_lon = resolve_pincode_coords_live(pincode)
        loc_key = pincode

    cache_key = f"blinkit::{loc_key}::{clean_q.lower()}::{pack_hint.lower()}"
    cached = LIVE_STORE_PRICE_CACHE.get(cache_key)
    if cached and cached[0] > time.time():
        return [dict(x) for x in cached[1]]

    if not bypass_cooldown and _BLINKIT_CLOUD_COOLDOWN_UNTIL > time.time():
        return []

    url = f"https://blinkit.com/v1/layout/search?q={quote_plus(clean_q)}&search_type=type_to_search"
    headers = {
        "lat": f"{resolved_lat:.4f}",
        "lon": f"{resolved_lon:.4f}",
        "app_client": "consumer_web",
        "Accept": "application/json",
        "Content-Type": "application/json",
        "User-Agent": (
            "Mozilla/5.0 (Linux; Android 14; Pixel 8) "
            "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36"
        ),
    }

    best_in_stock_score = -1.0
    best_in_stock_item: Optional[dict[str, Any]] = None
    best_oos_score = -1.0
    best_oos_item: Optional[dict[str, Any]] = None
    t0 = time.perf_counter()
    try:
        async with httpx.AsyncClient(timeout=httpx.Timeout(4.0, connect=2.5), follow_redirects=False) as client:
            resp = await client.post(url, headers=headers, json={})
        lat_ms = int((time.perf_counter() - t0) * 1000)
        if resp.status_code != 200:
            reason = f"Blinkit cloud egress returned HTTP {resp.status_code} — fallback active"
            _BLINKIT_CLOUD_LAST_REASON = reason
            if resp.status_code in (403, 429):
                _BLINKIT_CLOUD_COOLDOWN_UNTIL = time.time() + 180.0
            _record_scraper_stat("Blinkit", False, lat_ms, reason)
            return []
        payload = resp.json()
        _BLINKIT_CLOUD_COOLDOWN_UNTIL = 0.0
        _BLINKIT_CLOUD_LAST_REASON = ""
        _record_scraper_stat("Blinkit", True, lat_ms)
        snippets = ((payload.get("response") or {}).get("snippets") or []) if isinstance(payload, dict) else []
        for snip in snippets[:40]:
            if not isinstance(snip, dict):
                continue
            d = snip.get("data") or {}
            if not isinstance(d, dict):
                continue
            is_sold_out = bool(d.get("is_sold_out") is True)
            inv_raw = d.get("inventory")
            inv_num = int(inv_raw) if isinstance(inv_raw, (int, float)) else None
            prod_state = str(d.get("product_state") or "available").strip().lower()
            in_stock = (
                (not is_sold_out)
                and (inv_num is None or inv_num > 0)
                and prod_state not in ("out_of_stock", "sold_out", "unavailable", "notify_me")
            )

            cart_item = ((d.get("atc_action") or {}).get("add_to_cart") or {}).get("cart_item") or {}
            if not isinstance(cart_item, dict):
                cart_item = {}

            name = str(((d.get("name") or {}).get("text")) or cart_item.get("product_name") or "").strip()
            variant = str(
                ((d.get("variant") or {}).get("text"))
                or ((d.get("subtitle") or {}).get("text"))
                or cart_item.get("unit")
                or ""
            ).strip()
            if not name:
                continue
            full_title = f"{name} {variant}".strip() if variant and variant.lower() not in name.lower() else name

            score = score_live_product_match(full_title, clean_q, pack_hint)
            if score < 0:
                continue

            selling_raw = parse_price_number(cart_item.get("price") or ((d.get("normal_price") or {}).get("text")))
            if selling_raw <= 0 and in_stock:
                continue
            mrp_raw = parse_price_number(cart_item.get("mrp") or ((d.get("mrp") or {}).get("text")))
            if mrp_raw < selling_raw:
                mrp_raw = selling_raw

            if selling_raw > 0:
                mrp_val, selling_val = apply_catalog_price_accurate(selling_raw, cfg, explicit_mrp=mrp_raw)
            else:
                mrp_val, selling_val = 0.0, 0.0

            prid = str(cart_item.get("product_id") or d.get("product_id") or "").strip()
            slug = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-") or "product"
            direct_url = (
                f"https://blinkit.com/prn/{slug}/prid/{prid}"
                if prid and prid.isdigit()
                else f"https://blinkit.com/s/?q={quote_plus(clean_q)}"
            )
            img_raw = str(((d.get("image") or {}).get("url")) or cart_item.get("image_url") or "").strip()
            eta_raw = str((((d.get("eta_tag") or {}).get("title") or {}).get("text")) or "").strip() or "10–19 mins"
            pack_label = variant or extract_pack_size_label(full_title, pack_hint or "1 Pack")

            candidate = {
                "platform": "Blinkit",
                "category": category if category != "all" else "grocery",
                "product_name": full_title[:140],
                "pack_size": pack_label[:40],
                "image_url": img_raw if is_safe_http_url(img_raw) else "",
                "mrp": mrp_val,
                "selling_price": selling_val,
                "savings": float(max(0, round(mrp_val - selling_val))) if mrp_val > selling_val else 0.0,
                "affiliate_url": wrap_cuelinks_affiliate_url(direct_url, cfg),
                "delivery_time": eta_raw[:30] if in_stock else "Out of Stock",
                "brand_color": "#F8CB46",
                "source": "live_blinkit",
                "is_live_price": True,
                "in_stock": in_stock,
                "availability_status": "IN_STOCK" if in_stock else "NOTIFY_ME",
            }
            if in_stock:
                if score > best_in_stock_score or (
                    score == best_in_stock_score and best_in_stock_item and selling_val < best_in_stock_item["selling_price"]
                ):
                    best_in_stock_score = score
                    best_in_stock_item = candidate
            else:
                if score > best_oos_score:
                    best_oos_score = score
                    best_oos_item = candidate
    except Exception as exc:
        reason = f"Blinkit scraper unavailable ({type(exc).__name__}) — fallback active"
        _BLINKIT_CLOUD_COOLDOWN_UNTIL = time.time() + 180.0
        _BLINKIT_CLOUD_LAST_REASON = reason
        _record_scraper_stat(
            "Blinkit",
            False,
            int((time.perf_counter() - t0) * 1000),
            reason,
        )
        return []

    chosen = best_in_stock_item if (best_in_stock_item and best_in_stock_score >= best_oos_score - 5.0) else (best_oos_item or best_in_stock_item)
    if not chosen:
        return []
    LIVE_STORE_PRICE_CACHE[cache_key] = (time.time() + LIVE_STORE_PRICE_TTL_SEC, [dict(chosen)])
    return [chosen]


def _extract_flipkart_initial_state(html_text: str) -> Optional[dict[str, Any]]:
    marker = "window.__INITIAL_STATE__"
    idx = html_text.find(marker)
    if idx < 0:
        return None
    brace_idx = html_text.find("{", idx)
    if brace_idx < 0:
        return None
    try:
        parsed, _ = json.JSONDecoder().raw_decode(html_text[brace_idx:])
        return parsed if isinstance(parsed, dict) else None
    except Exception:
        return None


def _iter_flipkart_product_nodes(node: Any, limit: int = 40) -> list[dict[str, Any]]:
    found: list[dict[str, Any]] = []
    stack = [node]
    while stack and len(found) < limit:
        cur = stack.pop()
        if isinstance(cur, dict):
            if isinstance(cur.get("titles"), dict) and isinstance(cur.get("pricing"), dict):
                found.append(cur)
                continue
            for v in cur.values():
                if isinstance(v, (dict, list)):
                    stack.append(v)
        elif isinstance(cur, list):
            for v in reversed(cur):
                if isinstance(v, (dict, list)):
                    stack.append(v)
    return found


async def fetch_flipkart_live_items(
    query: str,
    category: str,
    cfg: AppConfig,
    pack_hint: str = "",
) -> list[dict[str, Any]]:
    clean_q = sanitize_store_search_query(query)
    if not clean_q:
        return []
    cache_key = f"flipkart::{clean_q.lower()}::{pack_hint.lower()}"
    cached = LIVE_STORE_PRICE_CACHE.get(cache_key)
    if cached and cached[0] > time.time():
        return [dict(x) for x in cached[1]]

    search_url = f"https://www.flipkart.com/search?q={quote_plus(clean_q)}"
    headers = {
        "User-Agent": (
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
            "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36"
        ),
        "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
        "Accept-Language": "en-IN,en;q=0.9",
    }

    best_in_stock_score = -1.0
    best_in_stock_item: Optional[dict[str, Any]] = None
    best_oos_score = -1.0
    best_oos_item: Optional[dict[str, Any]] = None
    t0 = time.perf_counter()
    try:
        async with httpx.AsyncClient(timeout=4.5, follow_redirects=True) as client:
            resp = await client.get(search_url, headers=headers)
        lat_ms = int((time.perf_counter() - t0) * 1000)
        if resp.status_code != 200:
            _record_scraper_stat("Flipkart", False, lat_ms, f"Flipkart search returned HTTP {resp.status_code}")
            return []
        if len(resp.text) < 2000:
            _record_scraper_stat("Flipkart", False, lat_ms, "Flipkart returned short/blocked HTML response")
            return []
        state = _extract_flipkart_initial_state(resp.text)
        if not state:
            _record_scraper_stat("Flipkart", False, lat_ms, "Flipkart __INITIAL_STATE__ missing (possible anti-bot/CAPTCHA)")
            return []
        _record_scraper_stat("Flipkart", True, lat_ms)

        for val in _iter_flipkart_product_nodes(state, limit=36):
            titles = val.get("titles") or {}
            title = str(titles.get("title") or "").strip()
            subtitle = str(titles.get("subtitle") or "").strip()
            full_title = f"{title} {subtitle}".strip() if subtitle and subtitle.lower() not in title.lower() else title
            if not full_title:
                continue

            avail = val.get("availability") or {}
            disp_state = str(avail.get("displayState") or "IN_STOCK").strip().upper()
            intent = str(avail.get("intent") or "positive").strip().lower()
            in_stock = (disp_state == "IN_STOCK") and (intent != "negative")

            pricing = val.get("pricing") or {}
            prices = pricing.get("prices") if isinstance(pricing.get("prices"), list) else []
            selling_raw = 0.0
            mrp_raw = 0.0
            for p in prices:
                if not isinstance(p, dict):
                    continue
                pval = parse_price_number(p.get("value"))
                if pval <= 0:
                    continue
                if p.get("strikeOff"):
                    mrp_raw = max(mrp_raw, pval)
                elif selling_raw <= 0:
                    selling_raw = pval
            if selling_raw <= 0 and in_stock:
                continue
            if mrp_raw < selling_raw:
                mrp_raw = selling_raw

            score = score_live_product_match(full_title, clean_q, pack_hint)
            if score < 0:
                continue

            if selling_raw > 0:
                mrp_val, selling_val = apply_catalog_price_accurate(selling_raw, cfg, explicit_mrp=mrp_raw)
            else:
                mrp_val, selling_val = 0.0, 0.0

            base_url = str(val.get("baseUrl") or "").strip()
            direct_url = (
                f"https://www.flipkart.com{base_url}"
                if base_url.startswith("/")
                else search_url
            )
            media = val.get("media") or {}
            imgs = media.get("images") if isinstance(media.get("images"), list) else []
            raw_img = ""
            if imgs and isinstance(imgs[0], dict):
                raw_img = (
                    str(imgs[0].get("url") or "")
                    .replace("{@width}", "416")
                    .replace("{@height}", "416")
                    .replace("{@quality}", "80")
                )

            candidate = {
                "platform": "Flipkart",
                "category": category if category != "all" else detect_query_category(clean_q, "all"),
                "product_name": full_title[:140],
                "pack_size": extract_pack_size_label(full_title, pack_hint or "1 Pack")[:40],
                "image_url": raw_img if is_safe_http_url(raw_img) else "",
                "mrp": mrp_val,
                "selling_price": selling_val,
                "savings": float(max(0, round(mrp_val - selling_val))) if mrp_val > selling_val else 0.0,
                "affiliate_url": wrap_cuelinks_affiliate_url(direct_url, cfg),
                "delivery_time": "1–3 days" if in_stock else "Out of Stock",
                "brand_color": "#2874F0",
                "source": "live_flipkart",
                "is_live_price": True,
                "in_stock": in_stock,
                "availability_status": "IN_STOCK" if in_stock else "NOTIFY_ME",
            }
            if in_stock:
                if score > best_in_stock_score or (
                    score == best_in_stock_score and best_in_stock_item and selling_val < best_in_stock_item["selling_price"]
                ):
                    best_in_stock_score = score
                    best_in_stock_item = candidate
            else:
                if score > best_oos_score:
                    best_oos_score = score
                    best_oos_item = candidate
    except Exception as exc:
        _record_scraper_stat(
            "Flipkart",
            False,
            int((time.perf_counter() - t0) * 1000),
            f"Flipkart scraper failed: {type(exc).__name__}: {str(exc)[:100]}",
        )
        return []

    chosen = best_in_stock_item if (best_in_stock_item and best_in_stock_score >= best_oos_score - 5.0) else (best_oos_item or best_in_stock_item)
    if not chosen:
        return []
    LIVE_STORE_PRICE_CACHE[cache_key] = (time.time() + LIVE_STORE_PRICE_TTL_SEC, [dict(chosen)])
    return [chosen]


async def fetch_amazon_live_items(
    query: str,
    category: str,
    cfg: AppConfig,
    pack_hint: str = "",
) -> list[dict[str, Any]]:
    """Lightweight direct Amazon India search scraper (4s cap) with graceful fallback."""
    clean_q = sanitize_store_search_query(query)
    if not clean_q:
        return []
    cache_key = f"amazon::{clean_q.lower()}::{pack_hint.lower()}"
    cached = LIVE_STORE_PRICE_CACHE.get(cache_key)
    if cached and cached[0] > time.time():
        return [dict(x) for x in cached[1]]

    search_url = f"https://www.amazon.in/s?k={quote_plus(clean_q)}"
    headers = {
        "User-Agent": (
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
            "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36"
        ),
        "Accept": "text/html,application/xhtml+xml",
        "Accept-Language": "en-IN,en;q=0.9",
    }
    t0 = time.perf_counter()
    best_score = -1.0
    best_item: Optional[dict[str, Any]] = None
    try:
        async with httpx.AsyncClient(timeout=httpx.Timeout(4.0, connect=2.2), follow_redirects=True) as client:
            resp = await client.get(search_url, headers=headers)
        lat_ms = int((time.perf_counter() - t0) * 1000)
        if resp.status_code != 200 or "Type the characters you see in this image" in resp.text[:6000]:
            _record_scraper_stat(
                "Amazon",
                False,
                lat_ms,
                f"Amazon direct check HTTP {resp.status_code} — fallback active",
                log_error=False,
            )
            return []

        blocks = resp.text.split('data-component-type="s-search-result"')[1:14]
        for blk in blocks:
            asin_m = re.search(r'data-asin="([A-Z0-9]{10})"', blk)
            title_m = re.search(r'<h2[^>]*>.*?<span[^>]*>([^<]{4,180})</span>', blk, re.S)
            price_m = re.search(r'class="a-price-whole">([0-9,]+)', blk)
            if not title_m or not price_m:
                continue
            title = html.unescape(re.sub(r"\s+", " ", title_m.group(1))).strip()[:140]
            selling_raw = parse_price_number(price_m.group(1))
            if selling_raw <= 0:
                continue
            mrp_m = re.search(r'class="a-price a-text-price"[^>]*>.*?<span class="a-offscreen">₹?([0-9,]+(?:\.[0-9]+)?)', blk, re.S)
            mrp_raw = parse_price_number(mrp_m.group(1)) if mrp_m else selling_raw
            if mrp_raw < selling_raw:
                mrp_raw = selling_raw

            score = score_live_product_match(title, clean_q, pack_hint)
            if score < 0:
                continue
            mrp_val, selling_val = apply_catalog_price_accurate(selling_raw, cfg, explicit_mrp=mrp_raw)
            asin = asin_m.group(1) if asin_m else ""
            direct_url = f"https://www.amazon.in/dp/{asin}" if asin else search_url
            img_m = re.search(r'src="(https://m\.media-amazon\.com/images/[^"]+)"', blk)
            raw_img = img_m.group(1) if img_m else ""

            candidate = {
                "platform": "Amazon",
                "category": category if category != "all" else detect_query_category(clean_q, "all"),
                "product_name": title,
                "pack_size": extract_pack_size_label(title, pack_hint or "1 Pack")[:40],
                "image_url": raw_img if is_safe_http_url(raw_img) else "",
                "mrp": mrp_val,
                "selling_price": selling_val,
                "savings": float(max(0, round(mrp_val - selling_val))) if mrp_val > selling_val else 0.0,
                "affiliate_url": wrap_cuelinks_affiliate_url(direct_url, cfg),
                "delivery_time": "1–2 Days",
                "brand_color": "#EA580C",
                "source": "live_amazon",
                "is_live_price": True,
                "in_stock": True,
                "availability_status": "IN_STOCK",
            }
            if score > best_score:
                best_score = score
                best_item = candidate

        if best_item:
            _record_scraper_stat("Amazon", True, lat_ms)
            LIVE_STORE_PRICE_CACHE[cache_key] = (time.time() + LIVE_STORE_PRICE_TTL_SEC, [dict(best_item)])
            return [best_item]
        _record_scraper_stat("Amazon", False, lat_ms, "Amazon direct HTML had no price match — fallback active", log_error=False)
        return []
    except Exception as exc:
        _record_scraper_stat(
            "Amazon",
            False,
            int((time.perf_counter() - t0) * 1000),
            f"Amazon fallback active ({type(exc).__name__})",
            log_error=False,
        )
        return []


async def _run_tasks_with_deadline(tasks: list[Any], per_task_timeout: float = 4.2) -> list[Any]:
    if not tasks:
        return []
    wrapped = [asyncio.wait_for(t, timeout=per_task_timeout) for t in tasks]
    return await asyncio.gather(*wrapped, return_exceptions=True)


@app.post("/api/prices/report-live")
async def report_live_observed_price(request: Request):
    body = await request.json()
    raw_pin = str(body.get("pincode") or "482001").strip()
    clean_pin = raw_pin if PINCODE_PATTERN.match(raw_pin) else "482001"
    raw_platform = str(body.get("platform") or "").strip()
    report_source = str(body.get("source") or "").strip().lower()
    if report_source not in ("device_api", "live_blinkit", "live_flipkart"):
        # Reject unlocated legacy WebView DOM scrapes so default IP dark stores cannot poison pin pricing
        return {
            "status": "ignored_legacy_webview",
            "platform": raw_platform,
            "pincode": clean_pin,
        }
    raw_query = sanitize_store_search_query(str(body.get("query") or body.get("product_name") or ""))
    product_name = str(body.get("product_name") or raw_query).strip()[:180]
    pack_size = str(body.get("pack_size") or extract_pack_size_label(product_name, "1 Pack")).strip()[:40]
    direct_url = str(body.get("direct_url") or "").strip()
    try:
        selling_price = float(body.get("selling_price") or 0)
    except Exception:
        selling_price = 0.0
    try:
        mrp = float(body.get("mrp") or 0)
    except Exception:
        mrp = 0.0

    if not raw_platform or not raw_query or selling_price < 1.0 or selling_price > 500000.0:
        raise HTTPException(status_code=400, detail="Invalid live price observation payload.")

    db = SessionLocal()
    try:
        stores = db.query(MarketplaceStore).filter(MarketplaceStore.is_active == True).all()
        store_map = {s.name.lower(): s.name for s in stores}
        canonical_platform = store_map.get(raw_platform.lower())
        if not canonical_platform:
            raise HTTPException(status_code=400, detail="Unsupported store platform.")

        matched_seed = find_exact_catalog_match(raw_query) or find_exact_catalog_match(product_name)
        if matched_seed and canonical_platform in matched_seed.get("rates", {}):
            ref = float(matched_seed["rates"][canonical_platform])
            if ref > 0 and (selling_price < ref * 0.25 or selling_price > ref * 4.0):
                raise HTTPException(status_code=422, detail="Reported price outside expected sanity band.")

        row = upsert_live_observed_price(
            db,
            pincode=clean_pin,
            platform=canonical_platform,
            query=raw_query,
            product_name=product_name,
            pack_size=pack_size,
            selling_price=selling_price,
            mrp=mrp,
            direct_url=direct_url,
        )
        if not row:
            raise HTTPException(status_code=400, detail="Could not record live price.")

        stale_prefix = f"{canonical_platform.lower()}::{clean_pin}::"
        for k in [k for k in LIVE_STORE_PRICE_CACHE if k.startswith(stale_prefix)]:
            LIVE_STORE_PRICE_CACHE.pop(k, None)

        return {
            "ok": True,
            "pincode": clean_pin,
            "platform": canonical_platform,
            "selling_price": row.selling_price,
            "mrp": row.mrp,
        }
    finally:
        db.close()


async def fetch_single_food_platform_rapidapi(
    platform: str,
    endpoint_url: str,
    api_key: str,
    query: str,
    pincode: str,
    cfg: AppConfig,
) -> list[dict[str, Any]]:
    if not endpoint_url or not api_key or not is_safe_public_https_url(endpoint_url):
        return []
    parsed = urlparse(endpoint_url)
    host = parsed.hostname or ""
    if _is_rapidapi_host_blocked(host):
        return []
    lat, lng = resolve_pincode_coords(pincode)
    brand_color = "#FC8019" if platform == "Swiggy" else "#E23744"
    default_eta = "25–35 mins" if platform == "Swiggy" else "25–40 mins"
    direct_base = (
        f"https://www.swiggy.com/search?query={quote_plus(query)}"
        if platform == "Swiggy"
        else f"https://www.zomato.com/search?q={quote_plus(query)}"
    )
    extracted: list[dict[str, Any]] = []
    try:
        async with httpx.AsyncClient(timeout=httpx.Timeout(4.0, connect=2.5), follow_redirects=False) as client:
            resp = await client.get(
                endpoint_url,
                params={
                    "q": query,
                    "query": query,
                    "dish": query,
                    "lat": str(lat),
                    "lng": str(lng),
                    "pincode": pincode,
                    "limit": "5",
                },
                headers={
                    "x-rapidapi-key": api_key,
                    "x-rapidapi-host": host,
                },
            )
            if resp.status_code != 200:
                msg = _classify_http_key_failure(f"RAPIDAPI_KEY ({platform})", resp.status_code, resp.text[:120])
                if resp.status_code in (401, 403, 429):
                    _mark_rapidapi_host_blocked(host, resp.status_code, msg)
                record_api_error("RAPIDAPI_KEY", msg)
                return []
            if len(resp.content) > 1_200_000:
                return []
            payload = resp.json()
            raw_list: list[Any] = []
            if isinstance(payload, list):
                raw_list = payload
            elif isinstance(payload, dict):
                data_block = payload.get("data")
                if isinstance(data_block, list):
                    raw_list = data_block
                elif isinstance(data_block, dict):
                    raw_list = (
                        data_block.get("dishes")
                        or data_block.get("restaurants")
                        or data_block.get("items")
                        or data_block.get("results")
                        or []
                    )
                else:
                    raw_list = (
                        payload.get("dishes")
                        or payload.get("restaurants")
                        or payload.get("items")
                        or payload.get("results")
                        or []
                    )

            for item in raw_list[:6]:
                if not isinstance(item, dict):
                    continue
                dish_title = str(
                    item.get("dish_name")
                    or item.get("item_name")
                    or item.get("name")
                    or item.get("title")
                    or ""
                ).strip()[:140]
                restaurant_name = str(
                    item.get("restaurant_name")
                    or (item.get("restaurant") if isinstance(item.get("restaurant"), str) else "")
                    or (
                        item.get("restaurant", {}).get("name")
                        if isinstance(item.get("restaurant"), dict)
                        else ""
                    )
                    or item.get("outlet_name")
                    or ""
                ).strip()[:120]
                if not dish_title and not restaurant_name:
                    continue
                base_price = parse_food_numeric_price(
                    item.get("price")
                    or item.get("defaultPrice")
                    or item.get("final_price")
                    or item.get("dish_price")
                    or item.get("cost_for_one")
                    or 0
                )
                if base_price <= 0:
                    continue
                mrp, selling = apply_price_markup(base_price, cfg)
                raw_rating = item.get("rating") or item.get("avgRating") or item.get("star_rating")
                rating_val = 0.0
                try:
                    rating_val = round(float(str(raw_rating or "0").replace("★", "").strip()), 1)
                except ValueError:
                    rating_val = 0.0
                eta = str(
                    item.get("delivery_time")
                    or item.get("eta")
                    or (item.get("sla", {}).get("slaString") if isinstance(item.get("sla"), dict) else "")
                    or default_eta
                ).strip()[:30]
                raw_img = str(
                    item.get("image_url")
                    or item.get("image")
                    or item.get("thumbnail")
                    or item.get("photo")
                    or ""
                ).strip()
                raw_url = str(item.get("url") or item.get("order_url") or item.get("deep_link") or "").strip()
                final_url = raw_url if is_safe_http_url(raw_url) else direct_base
                resolved_img = (
                    raw_img
                    if is_safe_http_url(raw_img)
                    else await resolve_dynamic_product_image(dish_title or query, "food")
                )
                extracted.append(
                    {
                        "platform": platform,
                        "category": "food",
                        "product_name": dish_title or f"{query} · {restaurant_name}",
                        "restaurant_name": restaurant_name or f"{platform} Partner Restaurant",
                        "rating": rating_val if 1.0 <= rating_val <= 5.0 else None,
                        "cuisine": str(item.get("cuisine") or item.get("cuisines") or "")[:60] or None,
                        "image_url": resolved_img,
                        "mrp": mrp,
                        "selling_price": selling,
                        "savings": round(max(0.0, mrp - selling), 2),
                        "affiliate_url": wrap_cuelinks_affiliate_url(final_url, cfg),
                        "delivery_time": eta,
                        "brand_color": brand_color,
                        "source": "rapidapi",
                    }
                )
    except Exception:
        return []
    return extracted


async def fetch_rapidapi_food_listings(
    api_key: str,
    query: str,
    pincode: str,
    cfg: AppConfig,
) -> list[dict[str, Any]]:
    if not api_key:
        return []
    swiggy_urls = [
        u
        for u in (
            (cfg.swiggy_scraper_url or "").strip(),
            os.getenv("RAPIDAPI_SWIGGY_URL", "").strip(),
            "https://swiggy-api-sh.p.rapidapi.com/search",
            "https://swiggy-food-delivery-api.p.rapidapi.com/search",
        )
        if u
    ]
    zomato_urls = [
        u
        for u in (
            (cfg.zomato_scraper_url or "").strip(),
            os.getenv("RAPIDAPI_ZOMATO_URL", "").strip(),
            "https://zomato-api-sh.p.rapidapi.com/search",
            "https://zomato-food-delivery-api.p.rapidapi.com/search",
        )
        if u
    ]

    async def try_platform(platform: str, urls: list[str]) -> list[dict[str, Any]]:
        seen: set[str] = set()
        for url in urls:
            if url in seen:
                continue
            seen.add(url)
            items = await fetch_single_food_platform_rapidapi(platform, url, api_key, query, pincode, cfg)
            if items:
                return items
        return []

    swiggy_res, zomato_res = await asyncio.gather(
        try_platform("Swiggy", swiggy_urls),
        try_platform("Zomato", zomato_urls),
    )
    return [*swiggy_res, *zomato_res]


# ---------------------------------------------------------------------------
# Consumer API Endpoints (Zero-Login Architecture)
# ---------------------------------------------------------------------------
@app.get("/app-ads.txt", response_class=PlainTextResponse)
def get_app_ads_txt():
    return PlainTextResponse(content=f"{APP_ADS_TXT_LINE}\n", media_type="text/plain; charset=utf-8")


@app.get("/health")
def health_check():
    return {"status": "ok", "app": "JhatpatCompare", "repo": "akashtyagi534-tech/JhatpatCompare-APK"}


@app.get("/ping")
def ping_keepalive():
    return {"status": "ok", "pong": True, "ts": int(time.time())}


TARGET_DEAL_STORES = ("Amazon", "Flipkart", "Myntra", "Ajio", "Meesho", "BigBasket", "Blinkit", "Zepto", "Swiggy", "Zomato")
TARGET_DEAL_STORE_BRAND_COLORS = {
    "Amazon": "#EA580C",
    "Flipkart": "#1D4ED8",
    "Myntra": "#DB2777",
    "Ajio": "#0F172A",
    "Meesho": "#9333EA",
    "BigBasket": "#65A30D",
    "Blinkit": "#F8CB46",
    "Zepto": "#7C3AED",
    "Swiggy": "#FC8019",
    "Zomato": "#E23744",
}
TARGET_DEAL_STORE_URLS = {
    "Amazon": "https://www.amazon.in",
    "Flipkart": "https://www.flipkart.com",
    "Myntra": "https://www.myntra.com",
    "Ajio": "https://www.ajio.com",
    "Meesho": "https://www.meesho.com",
    "BigBasket": "https://www.bigbasket.com",
    "Blinkit": "https://blinkit.com",
    "Zepto": "https://www.zeptonow.com",
    "Swiggy": "https://www.swiggy.com",
    "Zomato": "https://www.zomato.com",
}
SEEDED_FAKE_COUPON_CODES = {
    "BLINKUPI50",
    "ZEPTOFREE",
    "FKMIN50",
    "INSTA75",
    "BBSAVE100",
    "TRYNEW",
    "ZOMATO50",
    "AMZPAY5",
    "SUPERCOIN10",
}
LEGACY_FAKE_VOUCHER_CODES = {
    "BLK-9928-X82A",
    "ZPT-7712-M10P",
    "SWG-4821-F90C",
    "ZMT-6394-D12K",
    "AMZ-5521-K90L",
    "MYN-8314-Q27V",
    "FLK-6190-W44N",
    "BBK-4410-Q92R",
}
_CUELINKS_LIVE_CACHE: dict[str, Any] = {"ts": 0.0, "offers": [], "coupons": []}
_VERIFIED_LIVE_DEALS_CACHE: dict[str, dict[str, Any]] = {}
_NOTIFIED_DEAL_KEYS: dict[str, float] = {}
_LIVE_DEAL_SCAN_QUERIES = [
    ("Aashirvaad Shudh Chakki Atta 5kg", "grocery", "5kg"),
    ("Amul Taaza Toned Milk 1L", "grocery", "1L"),
    ("Fortune Sunlite Refined Sunflower Oil 1L", "grocery", "1L"),
    ("Tata Sampann Toor Dal 1kg", "grocery", "1kg"),
    ("boAt Airdopes", "electronics", ""),
    ("Nike Running Shoes", "fashion", ""),
]


def _normalize_db_coupon_code(raw: Any) -> str:
    s = str(raw or "").strip().upper()
    if not s or s.startswith("__NOCODE__"):
        return ""
    return s


def _match_store_token(s: str) -> str:
    low = (s or "").strip().lower()
    if not low:
        return ""
    if any(k in low for k in ("blinkit", "grofers")):
        return "Blinkit"
    if any(k in low for k in ("zeptonow", "zepto")):
        return "Zepto"
    if any(k in low for k in ("bigbasket", "big basket", "bbnow", "bigbasket.com")):
        return "BigBasket"
    if any(k in low for k in ("flipkart", "flipkart.com", "fkrt")):
        return "Flipkart"
    if any(k in low for k in ("myntra", "myntra.com")):
        return "Myntra"
    if any(k in low for k in ("ajio", "ajio.com")):
        return "Ajio"
    if any(k in low for k in ("meesho", "meesho.com")):
        return "Meesho"
    if any(k in low for k in ("amazon.in", "amazon", "amzn")):
        return "Amazon"
    if any(k in low for k in ("swiggy", "swiggy.com")):
        return "Swiggy"
    if any(k in low for k in ("zomato", "zomato.com")):
        return "Zomato"
    return ""


def _canonical_target_deal_store(raw_store: Any, url: str = "", text: str = "") -> str:
    for candidate in (str(raw_store or ""), str(url or "")):
        hit = _match_store_token(candidate)
        if hit:
            return hit
    text_low = (text or "").strip().lower()
    for store in TARGET_DEAL_STORES:
        if re.search(rf"\b{re.escape(store.lower())}\b", text_low):
            return store
    return ""


def _contains_placeholder_or_mock_text(*parts: Any) -> bool:
    joined = " ".join(str(p or "") for p in parts).strip().lower()
    if not joined:
        return False
    return any(
        bad in joined
        for bad in ("artibus", "lorem ipsum", "dummy", "mock deal", "fake deal", "placeholder", "test deal")
    )


def _parse_offer_dt(raw: Any) -> Optional[datetime]:
    s = str(raw or "").strip()
    if not s:
        return None
    s_clean = s.replace("Z", "+00:00")
    for candidate in (s_clean, s_clean.split("T")[0], s_clean.split(" ")[0]):
        for fmt in (None, "%Y-%m-%d", "%d-%m-%Y", "%d/%m/%Y", "%Y/%m/%d"):
            try:
                dt = datetime.fromisoformat(candidate) if fmt is None else datetime.strptime(candidate, fmt)
                if dt.tzinfo is not None:
                    dt = dt.astimezone(timezone.utc).replace(tzinfo=None)
                return dt
            except Exception:
                continue
    return None


def _is_offer_date_active(start_raw: Any, end_raw: Any) -> bool:
    now = datetime.utcnow()
    end_dt = _parse_offer_dt(end_raw)
    if end_dt is not None:
        # Treat date-only end_date as valid until end of that day UTC
        if end_dt.hour == 0 and end_dt.minute == 0 and end_dt.second == 0:
            end_dt = end_dt + timedelta(hours=23, minutes=59, seconds=59)
        if end_dt < now:
            return False
    start_dt = _parse_offer_dt(start_raw)
    if start_dt is not None and start_dt > now + timedelta(days=1):
        return False
    return True


def validate_verified_live_deal(item: dict[str, Any]) -> Optional[dict[str, Any]]:
    """Strictly validates a live product price drop before showing or notifying."""
    if not isinstance(item, dict):
        return None
    title = str(item.get("product_name") or item.get("title") or "").strip()
    raw_store = str(item.get("platform") or item.get("store") or "").strip()
    raw_url = str(item.get("affiliate_url") or item.get("direct_url") or item.get("url") or "").strip()
    if not title or not is_safe_http_url(raw_url):
        return None
    if _contains_placeholder_or_mock_text(title, raw_store, raw_url):
        return None

    store = _canonical_target_deal_store(raw_store, raw_url, title)
    if not store or store in ("Swiggy", "Zomato"):
        return None

    # Reject out-of-stock / Notify Me items strictly
    if item.get("in_stock") is not True:
        return None
    avail_str = f"{item.get('availability_status') or ''} {item.get('delivery_time') or ''}".strip().lower()
    if any(oos in avail_str for oos in ("notify", "out of stock", "sold out", "unavailable", "coming soon")):
        return None

    # Reject unverified estimated prices while allowing live store fetchers + verified fallback drops
    source = str(item.get("source") or "").strip().lower()
    price_source = str(item.get("price_source") or "").strip().lower()
    is_live = bool(
        item.get("is_live_price") is True
        or source in ("live_blinkit", "live_flipkart", "live_amazon", "rapidapi", "live_observed", "custom_feed", "curated_fallback_drop")
    )
    if not is_live or "estimated" in source or "estimated" in price_source:
        return None

    try:
        selling = round(float(item.get("selling_price") or 0.0), 2)
        mrp = round(float(item.get("mrp") or 0.0), 2)
    except Exception:
        return None
    if selling < 1.0 or mrp <= selling or (mrp - selling) < 1.0:
        return None
    discount_pct = round(((mrp - selling) / mrp) * 100.0, 1)
    if discount_pct <= 0.0 or discount_pct >= 90.0:
        return None

    savings = round(mrp - selling, 2)
    cat = str(item.get("category") or "grocery").strip().lower() or "grocery"
    if cat not in ("grocery", "electronics", "fashion", "all"):
        cat = detect_query_category(title, "all")
    if cat == "food":
        return None

    raw_img = str(item.get("image_url") or "").strip()
    return {
        "deal_id": f"drop::{store.lower()}::{re.sub(r'[^a-z0-9]+', '_', title.lower())[:50]}",
        "deal_type": "price_drop",
        "store": store,
        "platform": store,
        "title": title[:140],
        "description": f"Live verified ₹{int(round(savings))} ({int(round(discount_pct))}% OFF) price drop on {store} · In Stock",
        "category": cat,
        "pack_size": str(item.get("pack_size") or "")[:40],
        "mrp": mrp,
        "selling_price": selling,
        "savings": savings,
        "discount_pct": discount_pct,
        "in_stock": True,
        "is_live_price": True,
        "coupon_code": "",
        "affiliate_url": raw_url,
        "image_url": raw_img if is_safe_http_url(raw_img) else "",
        "delivery_time": str(item.get("delivery_time") or "")[:30],
        "brand_color": TARGET_DEAL_STORE_BRAND_COLORS.get(store, "#059669"),
        "source": source or "live_verified",
        "verified": True,
        "deep_link_query": title[:120],
    }


def validate_verified_live_coupon(offer: dict[str, Any]) -> Optional[dict[str, Any]]:
    """Strictly validates live Cuelinks offers/campaigns or verified coupons across 7 target stores."""
    if not isinstance(offer, dict):
        return None
    status_val = str(offer.get("status") or "active").strip().lower()
    if status_val in ("inactive", "expired", "paused", "disabled", "deleted"):
        return None
    title = str(offer.get("title") or offer.get("name") or "").strip()
    desc = str(offer.get("description") or offer.get("offer_description") or "").strip()
    code = str(offer.get("code") or offer.get("coupon_code") or "").strip().upper()[:40]
    raw_store = str(
        offer.get("platform")
        or offer.get("store")
        or offer.get("merchant")
        or offer.get("campaign_name")
        or offer.get("advertiser")
        or ""
    ).strip()
    raw_url = str(
        offer.get("affiliate_url")
        or offer.get("url")
        or offer.get("tracking_url")
        or offer.get("landing_page")
        or TARGET_DEAL_STORE_URLS.get(_canonical_target_deal_store(raw_store, "", title), "")
    ).strip()
    if not title or not is_safe_http_url(raw_url):
        return None
    if code and code in SEEDED_FAKE_COUPON_CODES:
        return None
    if _contains_placeholder_or_mock_text(title, desc, code, raw_store, raw_url):
        return None
    if not _is_offer_date_active(offer.get("start_date"), offer.get("end_date")):
        return None

    store = _canonical_target_deal_store(raw_store, raw_url, f"{title} {desc}")
    if not store:
        return None

    cat = (
        "grocery"
        if store in ("BigBasket", "Blinkit", "Zepto")
        else ("food" if store in ("Swiggy", "Zomato") else "shopping")
    )
    raw_min = offer.get("min_order") or offer.get("minimum_order") or 0
    try:
        min_order = max(0, int(float(raw_min or 0)))
    except Exception:
        min_order = 0

    return {
        "id": offer.get("id") or f"cue::{store.lower()}::{re.sub(r'[^a-z0-9]+', '_', (code or title).lower())[:40]}",
        "deal_id": f"offer::{store.lower()}::{re.sub(r'[^a-z0-9]+', '_', (code or title).lower())[:45]}",
        "deal_type": "coupon" if code else "offer",
        "platform": store,
        "store": store,
        "code": code,
        "title": title[:160],
        "description": (desc or f"Verified active {store} offer via Cuelinks")[:280],
        "min_order": min_order,
        "brand_color": TARGET_DEAL_STORE_BRAND_COLORS.get(store, "#059669"),
        "affiliate_url": raw_url,
        "start_date": str(offer.get("start_date") or "")[:32],
        "end_date": str(offer.get("end_date") or "")[:32],
        "category": cat,
        "in_stock": True,
        "is_live_price": True,
        "verified": True,
        "source": str(offer.get("source") or "cuelinks_live"),
        "deep_link_query": store if not code else f"{store} {code}",
    }


def _extract_cuelinks_records(payload: Any) -> list[dict[str, Any]]:
    if isinstance(payload, list):
        return [x for x in payload if isinstance(x, dict)]
    if not isinstance(payload, dict):
        return []
    for key in ("offers", "campaigns", "data", "results"):
        val = payload.get(key)
        if isinstance(val, list):
            return [x for x in val if isinstance(x, dict)]
    return []


def _parse_cuelinks_raw_item(raw: dict[str, Any], cfg: AppConfig, is_campaign: bool = False) -> Optional[dict[str, Any]]:
    title = str(
        raw.get("title")
        or raw.get("offer_title")
        or raw.get("campaign_name")
        or raw.get("name")
        or ""
    ).strip()
    campaign_obj = raw.get("campaign") if isinstance(raw.get("campaign"), dict) else {}
    merchant = str(
        raw.get("campaign_name")
        or raw.get("merchant")
        or raw.get("advertiser_name")
        or campaign_obj.get("name")
        or raw.get("domain")
        or raw.get("name")
        or ""
    ).strip()
    desc = str(raw.get("description") or raw.get("offer_description") or raw.get("payout_text") or "").strip()
    code = str(raw.get("coupon_code") or raw.get("code") or raw.get("promo_code") or "").strip().upper()
    raw_url = str(
        raw.get("affiliate_url")
        or raw.get("url")
        or raw.get("tracking_url")
        or raw.get("campaign_url")
        or raw.get("domain")
        or ""
    ).strip()
    if raw_url and not raw_url.startswith(("http://", "https://")) and "." in raw_url:
        raw_url = f"https://{raw_url}"
    aff_url = wrap_cuelinks_affiliate_url(raw_url, cfg) if is_safe_http_url(raw_url) else ""
    if is_campaign and not code and not desc and title:
        payout = str(raw.get("payout") or raw.get("payout_type") or "").strip()
        desc = f"Verified active {merchant or title} partner store offer" + (f" · {payout}" if payout else "")
    return validate_verified_live_coupon(
        {
            "id": raw.get("id"),
            "platform": merchant or title,
            "code": code,
            "title": title,
            "description": desc,
            "url": raw_url,
            "affiliate_url": aff_url or raw_url,
            "start_date": raw.get("start_date") or raw.get("starts_at") or "",
            "end_date": raw.get("end_date") or raw.get("ends_at") or raw.get("expiry_date") or "",
            "status": raw.get("status") or ("active" if raw.get("is_active", True) else "inactive"),
            "source": "cuelinks_live",
        }
    )


async def fetch_cuelinks_live_offers(cfg: AppConfig, force_refresh: bool = False) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    """Fetches real, verified active offers and coupon codes from Cuelinks Campaigns & Offers APIs."""
    api_key = (os.getenv("CUELINKS_API_KEY", "").strip() or (cfg.cuelinks_api_key_db or "").strip())
    if not api_key:
        _CUELINKS_LIVE_CACHE.update({"ts": time.time(), "offers": [], "coupons": []})
        return ([], [])

    now_ts = time.time()
    if not force_refresh and (now_ts - float(_CUELINKS_LIVE_CACHE.get("ts") or 0.0)) < 1800:
        return (
            [dict(x) for x in _CUELINKS_LIVE_CACHE.get("offers", [])],
            [dict(x) for x in _CUELINKS_LIVE_CACHE.get("coupons", [])],
        )

    endpoints = [
        ("https://www.cuelinks.com/api/v2/offers.json?per_page=100", {"Authorization": f'Token token="{api_key}"', "Accept": "application/json"}, False),
        ("https://developers.cuelinks.com/pub_api/v3/offers?per_page=100", {"Authorization": f"Token {api_key}", "Accept": "application/json"}, False),
        ("https://www.cuelinks.com/api/v2/campaigns.json?per_page=100", {"Authorization": f'Token token="{api_key}"', "Accept": "application/json"}, True),
    ]
    verified_offers: list[dict[str, Any]] = []
    seen_keys: set[str] = set()
    cue_errors: list[str] = []
    any_cue_ok = False

    async with httpx.AsyncClient(timeout=8.0, follow_redirects=False) as client:
        async def _fetch_cue_endpoint(url: str, hdrs: dict[str, str], is_campaign: bool) -> list[dict[str, Any]]:
            nonlocal any_cue_ok
            out: list[dict[str, Any]] = []
            try:
                resp = await client.get(url, headers=hdrs)
                if resp.status_code != 200:
                    cue_errors.append(_classify_http_key_failure("CUELINKS_API_KEY", resp.status_code, resp.text[:120]))
                    return []
                any_cue_ok = True
                if len(resp.content) > 2_000_000:
                    return []
                for rec in _extract_cuelinks_records(resp.json()):
                    parsed = _parse_cuelinks_raw_item(rec, cfg, is_campaign=is_campaign)
                    if parsed:
                        out.append(parsed)
            except Exception as exc:
                cue_errors.append(f"CUELINKS_API_KEY failed: {type(exc).__name__}: {str(exc)[:100]}")
                return []
            return out

        batches = await asyncio.gather(
            *(_fetch_cue_endpoint(u, h, ic) for u, h, ic in endpoints),
            return_exceptions=True,
        )
        for batch in batches:
            if not isinstance(batch, list):
                continue
            for parsed in batch:
                dedup_key = f"{parsed['store'].lower()}::{(parsed['code'] or parsed['title']).lower()}"
                if dedup_key in seen_keys:
                    continue
                seen_keys.add(dedup_key)
                verified_offers.append(parsed)

    if not any_cue_ok and cue_errors:
        record_api_error("CUELINKS_API_KEY", cue_errors[0])

    verified_coupons = [o for o in verified_offers if o.get("code")]
    _CUELINKS_LIVE_CACHE.update(
        {"ts": time.time(), "offers": verified_offers, "coupons": verified_coupons}
    )
    return (verified_offers, verified_coupons)


def _build_curated_catalog_deals_fallback(cfg: AppConfig, limit: int = 18) -> list[dict[str, Any]]:
    """Builds verified fallback price-drop deals from ALL_IN_ONE_CATALOG across 6 Indian stores."""
    allowed_deal_stores = {"Amazon", "Flipkart", "Myntra", "BigBasket", "Blinkit", "Zepto"}
    deals: list[dict[str, Any]] = []
    for prod in ALL_IN_ONE_CATALOG:
        mrp_base = float(prod.get("mrp") or 0)
        rates = prod.get("rates") or {}
        if mrp_base <= 0 or not isinstance(rates, dict):
            continue
        best_store = ""
        best_sell = 0.0
        for st_name, rate in rates.items():
            if st_name not in allowed_deal_stores:
                continue
            r_val = float(rate or 0)
            if 0 < r_val < mrp_base and (best_sell == 0.0 or r_val < best_sell):
                best_store = st_name
                best_sell = r_val
        if not best_store or best_sell <= 0:
            continue
        mrp_val, selling_val = apply_catalog_price_accurate(best_sell, cfg, explicit_mrp=mrp_base)
        if selling_val >= mrp_val:
            continue
        pct = round(((mrp_val - selling_val) / mrp_val) * 100.0, 1)
        if pct < 4.0:
            continue
        raw_url = build_store_search_url_by_name(best_store, prod["search_query"])
        lock_key = build_canonical_image_lock_key(prod["search_query"])
        cached_img = LOCKED_CANONICAL_IMAGE_CACHE.get(lock_key) or DYNAMIC_IMAGE_CACHE.get(prod["search_query"].lower(), "")
        if not is_safe_http_url(cached_img):
            cached_img = f"https://tse2.mm.bing.net/th?q={quote(prod['image_query'] + ' product India')}&w=400&h=400&c=7&rs=1&p=0"
        deals.append(
            {
                "platform": best_store,
                "category": prod.get("category") or "grocery",
                "product_name": prod["title"],
                "pack_size": prod.get("variant") or "",
                "mrp": mrp_val,
                "selling_price": selling_val,
                "image_url": cached_img,
                "affiliate_url": wrap_cuelinks_affiliate_url(raw_url, cfg),
                "in_stock": True,
                "is_live_price": True,
                "source": "curated_fallback_drop",
            }
        )
        if len(deals) >= limit:
            break
    return deals


async def fetch_verified_live_price_drops(
    db: Any,
    cfg: AppConfig,
    pincode: str = "482001",
    lat: Optional[float] = None,
    lng: Optional[float] = None,
    force_refresh: bool = False,
) -> list[dict[str, Any]]:
    """Collects live in-stock price drops with strict 4s per-store cap and curated fallback."""
    clean_pin = pincode.strip() if PINCODE_PATTERN.match((pincode or "").strip()) else "482001"
    cache_bucket = _VERIFIED_LIVE_DEALS_CACHE.get(clean_pin)
    if not force_refresh and cache_bucket and (time.time() - float(cache_bucket.get("ts") or 0.0)) < 900:
        return [dict(x) for x in cache_bucket.get("items", [])]

    candidates: list[dict[str, Any]] = []
    # 1. Recent live verified store observations reported in the last 3 hours where MRP > selling_price
    cutoff = datetime.utcnow() - timedelta(hours=3)
    try:
        obs_rows = (
            db.query(LiveObservedPrice)
            .filter(
                LiveObservedPrice.pincode == clean_pin,
                LiveObservedPrice.updated_at >= cutoff,
                LiveObservedPrice.mrp > LiveObservedPrice.selling_price,
                LiveObservedPrice.selling_price > 0,
            )
            .order_by(LiveObservedPrice.updated_at.desc())
            .limit(40)
            .all()
        )
        for row in obs_rows:
            store_norm = _canonical_target_deal_store(row.platform, row.direct_url or "", row.product_name or "")
            if not store_norm:
                continue
            direct_u = (row.direct_url or "").strip() or TARGET_DEAL_STORE_URLS.get(store_norm, "")
            candidates.append(
                {
                    "platform": store_norm,
                    "product_name": row.product_name or row.query_key,
                    "pack_size": row.pack_size or "",
                    "mrp": row.mrp,
                    "selling_price": row.selling_price,
                    "affiliate_url": wrap_cuelinks_affiliate_url(direct_u, cfg) if is_safe_http_url(direct_u) else "",
                    "in_stock": True,
                    "is_live_price": True,
                    "source": "live_observed",
                }
            )
    except Exception:
        pass

    # 2. Direct live store API scans across Blinkit, Flipkart, Amazon, and active RapidAPI (strict 4s cap per task)
    unified_rapid_key = resolve_secret("RAPIDAPI_KEY", cfg.rapidapi_key_db)
    tasks = []
    for query, cat, pack_hint in _LIVE_DEAL_SCAN_QUERIES[:4]:
        if cat == "grocery":
            tasks.append(fetch_blinkit_live_items(query, clean_pin, cat, cfg, pack_hint=pack_hint, lat=lat, lng=lng))
        tasks.append(fetch_flipkart_live_items(query, cat, cfg, pack_hint=pack_hint))
        tasks.append(fetch_amazon_live_items(query, cat, cfg, pack_hint=pack_hint))
        if cfg.enable_rapidapi_scraper and unified_rapid_key:
            api_url = (
                cfg.grocery_scraper_url
                if cat == "grocery"
                else (cfg.fashion_scraper_url if cat == "fashion" else cfg.ecommerce_scraper_url)
            )
            if api_url:
                tasks.append(fetch_rapidapi_items(api_url, unified_rapid_key, query, clean_pin, cat, cfg))

    if tasks:
        batches = await _run_tasks_with_deadline(tasks, per_task_timeout=4.2)
        for batch in batches:
            if isinstance(batch, list):
                for item in batch:
                    if isinstance(item, dict):
                        if item.get("source") == "rapidapi" and "in_stock" not in item:
                            item["in_stock"] = True
                            item["is_live_price"] = True
                        candidates.append(item)

    if cfg.enable_custom_json_feed and cfg.custom_json_feed_url and is_safe_public_https_url(cfg.custom_json_feed_url):
        try:
            async with httpx.AsyncClient(timeout=4.0, follow_redirects=False) as client:
                resp = await client.get(cfg.custom_json_feed_url, headers={"Accept": "application/json"})
                if resp.status_code == 200 and len(resp.content) <= 512_000:
                    feed_items = resp.json()
                    if isinstance(feed_items, list):
                        for fi in feed_items[:60]:
                            if isinstance(fi, dict):
                                candidates.append(
                                    {
                                        "platform": fi.get("platform") or fi.get("store") or "",
                                        "product_name": fi.get("name") or fi.get("title") or "",
                                        "mrp": fi.get("mrp") or 0,
                                        "selling_price": fi.get("price") or fi.get("selling_price") or 0,
                                        "affiliate_url": wrap_cuelinks_affiliate_url(str(fi.get("url") or ""), cfg),
                                        "image_url": fi.get("image_url") or "",
                                        "in_stock": fi.get("in_stock", True) is True,
                                        "is_live_price": True,
                                        "source": "custom_feed",
                                    }
                                )
        except Exception:
            pass

    if len(candidates) < 8:
        candidates.extend(_build_curated_catalog_deals_fallback(cfg, limit=18))

    validated: list[dict[str, Any]] = []
    seen_ids: set[str] = set()
    for cand in candidates:
        v = validate_verified_live_deal(cand)
        if not v:
            continue
        if v["deal_id"] in seen_ids:
            continue
        seen_ids.add(v["deal_id"])
        validated.append(v)

    validated.sort(key=lambda d: (float(d.get("discount_pct") or 0.0), float(d.get("savings") or 0.0)), reverse=True)
    _VERIFIED_LIVE_DEALS_CACHE[clean_pin] = {"ts": time.time(), "items": validated[:40]}
    return [dict(x) for x in validated[:40]]


def _reapply_cuelinks_wrapping_on_cached_deals(payload: dict[str, Any], cfg: AppConfig) -> dict[str, Any]:
    out = dict(payload)
    for key in ("deals", "coupons", "price_drops"):
        rows = out.get(key)
        if not isinstance(rows, list):
            continue
        new_rows = []
        for item in rows:
            if not isinstance(item, dict):
                continue
            cp = dict(item)
            aff = str(cp.get("affiliate_url") or "").strip()
            if aff and "linksredirect.com" not in aff and is_safe_http_url(aff):
                cp["affiliate_url"] = wrap_cuelinks_affiliate_url(aff, cfg)
            new_rows.append(cp)
        out[key] = new_rows
    out["cuelinks_pub_id_active"] = bool(_resolve_cuelinks_pub_id(cfg))
    return out


async def get_verified_live_deals_and_coupons(
    db: Any,
    cfg: AppConfig,
    pincode: str = "482001",
    store_filter: str = "",
    category: str = "all",
    limit: int = 40,
    lat: Optional[float] = None,
    lng: Optional[float] = None,
    force_refresh: bool = False,
) -> dict[str, Any]:
    cuelinks_offers, cuelinks_coupons = await fetch_cuelinks_live_offers(cfg, force_refresh=force_refresh)
    live_drops = await fetch_verified_live_price_drops(db, cfg, pincode=pincode, lat=lat, lng=lng, force_refresh=force_refresh)

    db_offers = get_active_coupons_list(db)
    merged_coupons: list[dict[str, Any]] = []
    seen_codes: set[str] = set()
    for c in cuelinks_coupons + db_offers:
        code = str(c.get("code") or "").strip().upper()
        if not code or code in seen_codes:
            continue
        seen_codes.add(code)
        merged_coupons.append(c)

    deals: list[dict[str, Any]] = []
    seen_deal_ids: set[str] = set()
    for d in live_drops + cuelinks_offers + db_offers:
        did = str(d.get("deal_id") or "")
        if not did or did in seen_deal_ids:
            continue
        seen_deal_ids.add(did)
        deals.append(d)

    clean_store = store_filter.strip().lower()
    if clean_store and clean_store != "all":
        deals = [d for d in deals if str(d.get("store") or "").lower() == clean_store]
        merged_coupons = [c for c in merged_coupons if str(c.get("platform") or "").lower() == clean_store]

    clean_cat = category.strip().lower()
    if clean_cat and clean_cat != "all":
        deals = [d for d in deals if str(d.get("category") or "all").lower() in (clean_cat, "all")]

    safe_limit = max(1, min(100, limit))
    cuelinks_configured = bool(os.getenv("CUELINKS_API_KEY", "").strip() or (cfg.cuelinks_api_key_db or "").strip())
    return {
        "deals": deals[:safe_limit],
        "coupons": merged_coupons[:safe_limit],
        "price_drops": [d for d in deals if d.get("deal_type") == "price_drop"][:safe_limit],
        "stores_covered": list(TARGET_DEAL_STORES),
        "cuelinks_configured": cuelinks_configured,
        "verified_only": True,
        "pincode": pincode.strip() if PINCODE_PATTERN.match((pincode or "").strip()) else "482001",
    }


def get_active_coupons_list(db, platforms: Optional[list[str]] = None) -> list[dict[str, Any]]:
    rows = db.query(PromoCoupon).filter(PromoCoupon.is_active == True).order_by(PromoCoupon.id.desc()).all()
    cfg = db.query(AppConfig).first()
    verified: list[dict[str, Any]] = []
    seen_keys: set[str] = set()

    for c in rows:
        code_clean = _normalize_db_coupon_code(c.code)
        if code_clean in SEEDED_FAKE_COUPON_CODES:
            continue
        store_norm = _canonical_target_deal_store(c.platform, c.affiliate_url or "", c.title)
        if not store_norm:
            continue
        raw_url = (c.affiliate_url or "").strip() if is_safe_http_url((c.affiliate_url or "").strip()) else TARGET_DEAL_STORE_URLS.get(store_norm, "")
        valid = validate_verified_live_coupon(
            {
                "id": c.id,
                "platform": store_norm,
                "code": code_clean,
                "title": c.title,
                "description": c.description,
                "min_order": c.min_order,
                "end_date": c.end_date or "",
                "url": raw_url,
                "affiliate_url": wrap_cuelinks_affiliate_url(raw_url, cfg) if cfg and raw_url and "linksredirect.com" not in raw_url else raw_url,
                "source": "verified_admin",
            }
        )
        if valid:
            dedup_key = f"{store_norm.lower()}::{(code_clean or c.title).lower()}"
            if dedup_key not in seen_keys:
                seen_keys.add(dedup_key)
                verified.append(valid)

    for c in _CUELINKS_LIVE_CACHE.get("offers", []):
        code_up = str(c.get("code") or "").strip().upper()
        if code_up and code_up in SEEDED_FAKE_COUPON_CODES:
            continue
        dedup_key = f"{str(c.get('store') or '').lower()}::{(code_up or c.get('title') or '').lower()}"
        if dedup_key in seen_keys:
            continue
        seen_keys.add(dedup_key)
        verified.append(dict(c))

    if platforms:
        pset = {(_canonical_target_deal_store(p) or p).lower() for p in platforms}
        verified = [c for c in verified if str(c.get("platform") or "").lower() in pset]

    return verified


async def _compute_deals_payload(
    pincode: str,
    store: str,
    category: str,
    limit: int,
    lat: Optional[float],
    lng: Optional[float],
    force_refresh: bool,
) -> dict[str, Any]:
    db = SessionLocal()
    try:
        db.expire_all()
        cfg = db.query(AppConfig).order_by(AppConfig.id.asc()).first() or AppConfig()
        payload = await get_verified_live_deals_and_coupons(
            db,
            cfg,
            pincode=pincode,
            store_filter=store,
            category=category,
            limit=limit,
            lat=lat,
            lng=lng,
            force_refresh=force_refresh,
        )
        payload["cuelinks_pub_id_active"] = bool(_resolve_cuelinks_pub_id(cfg))
        return payload
    finally:
        db.close()


async def _bg_refresh_swr_deals(
    swr_key: str,
    pincode: str,
    store: str,
    category: str,
    limit: int,
    lat: Optional[float],
    lng: Optional[float],
) -> None:
    if swr_key in _SWR_REFRESHING_KEYS:
        return
    _SWR_REFRESHING_KEYS.add(swr_key)
    try:
        fresh = await _compute_deals_payload(pincode, store, category, limit, lat, lng, force_refresh=True)
        _swr_cache_set(swr_key, fresh)
    except Exception:
        pass
    finally:
        _SWR_REFRESHING_KEYS.discard(swr_key)


@app.get("/api/deals/live")
@app.get("/api/deals")
async def api_live_verified_deals(
    pincode: str = "482001",
    store: str = "",
    category: str = "all",
    limit: int = 40,
    lat: Optional[float] = None,
    lng: Optional[float] = None,
    refresh: bool = False,
):
    clean_pin = pincode.strip() if PINCODE_PATTERN.match((pincode or "").strip()) else "482001"
    safe_limit = max(1, min(100, limit))
    swr_key = f"deals::{clean_pin}::{store.strip().lower()}::{category.strip().lower()}::{safe_limit}"
    db = SessionLocal()
    try:
        db.expire_all()
        cfg = db.query(AppConfig).order_by(AppConfig.id.asc()).first() or AppConfig()
        if not refresh:
            cached_payload, is_stale = _swr_cache_get(swr_key, fresh_ttl=900.0, stale_ttl=7200.0)
            if cached_payload is not None:
                if is_stale:
                    asyncio.create_task(
                        _bg_refresh_swr_deals(swr_key, clean_pin, store, category, safe_limit, lat, lng)
                    )
                return _reapply_cuelinks_wrapping_on_cached_deals(cached_payload, cfg)

        payload = await get_verified_live_deals_and_coupons(
            db,
            cfg,
            pincode=clean_pin,
            store_filter=store,
            category=category,
            limit=safe_limit,
            lat=lat,
            lng=lng,
            force_refresh=refresh,
        )
        payload["cuelinks_pub_id_active"] = bool(_resolve_cuelinks_pub_id(cfg))
        _swr_cache_set(swr_key, payload)
        return payload
    finally:
        db.close()


def get_today_ist_date_str() -> str:
    ist_now = datetime.now(timezone.utc) + timedelta(hours=5, minutes=30)
    return ist_now.strftime("%Y-%m-%d")


def build_public_ad_settings_payload(cfg: AppConfig) -> dict[str, Any]:
    ads_enabled = True if cfg.ads_enabled is None else bool(cfg.ads_enabled)
    return {
        "enable_ads": ads_enabled,
        "ads_enabled": ads_enabled,
        "admob_app_id": resolve_live_admob_id(cfg.admob_app_id, DEFAULT_LIVE_ADMOB_APP_ID),
        "admob_banner_id": resolve_live_admob_id(cfg.admob_banner_id, DEFAULT_LIVE_ADMOB_BANNER_ID),
        "admob_interstitial_id": resolve_live_admob_id(cfg.admob_interstitial_id, DEFAULT_LIVE_ADMOB_INTERSTITIAL_ID),
        "admob_app_open_id": resolve_live_admob_id(cfg.admob_app_open_id, DEFAULT_LIVE_ADMOB_APP_OPEN_ID),
        "web_adsense_client_id": (cfg.web_adsense_client_id or "").strip(),
        "web_adsense_slot_id": (cfg.web_adsense_slot_id or "").strip(),
        "custom_sponsor_enabled": bool(cfg.custom_sponsor_enabled),
        "custom_sponsor_title": (cfg.custom_sponsor_title or "").strip(),
        "custom_sponsor_image_url": (cfg.custom_sponsor_image_url or "").strip(),
        "custom_sponsor_click_url": (cfg.custom_sponsor_click_url or "").strip(),
        "interstitial_search_interval": 3,
        "show_ad_before_voucher": True,
        "show_ad_before_share": bool(cfg.show_ad_before_share),
        "app_open_cooldown_hours": 4,
    }


@app.get("/api/settings")
@app.get("/api/ads/config")
def get_ads_config():
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        return build_public_ad_settings_payload(cfg)
    finally:
        db.close()


DEFAULT_PLAY_STORE_URL = "https://play.google.com/store/apps/details?id=com.jhatpatcompare.jhatpat_compare"
DEFAULT_GITHUB_REPO = os.getenv("GITHUB_REPO", "akashtyagi534-tech/JhatpatCompare-APK").strip()
DEFAULT_CLIENT_APK_URL = (
    f"https://github.com/{DEFAULT_GITHUB_REPO}/releases/latest/download/JhatpatCompare-Client-arm64.apk"
)
DEFAULT_ADMIN_APK_URL = (
    f"https://github.com/{DEFAULT_GITHUB_REPO}/releases/latest/download/JhatpatAdmin-Panel-arm64.apk"
)
_GITHUB_RELEASE_CACHE: dict[str, Any] = {"fetched_at": 0.0, "data": None}
_LAST_VERSION_SYNC_AT: float = 0.0


def parse_semver_tuple(raw: str) -> tuple[int, int, int]:
    cleaned = (raw or "").strip().lstrip("vV").split("+", 1)[0].split("-", 1)[0]
    parts = cleaned.split(".")
    nums: list[int] = []
    for i in range(3):
        try:
            nums.append(int(re.sub(r"\D", "", parts[i]) or "0") if i < len(parts) else 0)
        except Exception:
            nums.append(0)
    return (nums[0], nums[1], nums[2])


async def fetch_latest_github_release_info(force: bool = False) -> Optional[dict[str, Any]]:
    now = time.time()
    if not force and _GITHUB_RELEASE_CACHE["data"] is not None and (now - _GITHUB_RELEASE_CACHE["fetched_at"]) < 300:
        return _GITHUB_RELEASE_CACHE["data"]
    url = f"https://api.github.com/repos/{DEFAULT_GITHUB_REPO}/releases/latest"
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "JhatpatCompare/2.0"}
    gh_tok = os.getenv("GITHUB_TOKEN", "").strip()
    if gh_tok:
        headers["Authorization"] = f"Bearer {gh_tok}"
    try:
        async with httpx.AsyncClient(timeout=5.0, follow_redirects=True) as client:
            resp = await client.get(url, headers=headers)
            if resp.status_code != 200:
                _GITHUB_RELEASE_CACHE["fetched_at"] = now
                return _GITHUB_RELEASE_CACHE["data"]
            payload = resp.json()
            tag = str(payload.get("tag_name") or "").strip().lstrip("vV")
            if not tag or not re.match(r"^\d+\.\d+\.\d+", tag):
                _GITHUB_RELEASE_CACHE["fetched_at"] = now
                return _GITHUB_RELEASE_CACHE["data"]
            clean_ver = ".".join(str(x) for x in parse_semver_tuple(tag))
            client_apk = ""
            admin_apk = ""
            for asset in payload.get("assets") or []:
                if not isinstance(asset, dict):
                    continue
                name = str(asset.get("name") or "")
                dl = str(asset.get("browser_download_url") or "").strip()
                if not is_safe_http_url(dl):
                    continue
                if "admin" in name.lower() and name.lower().endswith(".apk"):
                    admin_apk = dl
                elif name.lower().endswith(".apk") and not client_apk:
                    client_apk = dl
            raw_notes = str(payload.get("body") or "").strip()
            clean_notes = re.sub(r"\s+", " ", raw_notes)[:280]
            parsed = {
                "version": clean_ver,
                "client_apk_url": client_apk or DEFAULT_CLIENT_APK_URL,
                "admin_apk_url": admin_apk or DEFAULT_ADMIN_APK_URL,
                "release_notes": clean_notes,
            }
            _GITHUB_RELEASE_CACHE["data"] = parsed
            _GITHUB_RELEASE_CACHE["fetched_at"] = now
            return parsed
    except Exception:
        _GITHUB_RELEASE_CACHE["fetched_at"] = now
        return _GITHUB_RELEASE_CACHE["data"]


async def announce_app_update_if_new(
    db,
    cfg: AppConfig,
    version: str,
    message: str,
    apk_url: str,
    force_push: bool = False,
) -> bool:
    clean_ver = version.strip()
    if not clean_ver:
        return False
    if not force_push:
        res = db.execute(
            text(
                "UPDATE app_config SET last_announced_app_version = :ver "
                "WHERE id = :cid AND (last_announced_app_version IS NULL OR last_announced_app_version != :ver)"
            ),
            {"ver": clean_ver, "cid": cfg.id},
        )
        if not res.rowcount:
            return False
    else:
        cfg.last_announced_app_version = clean_ver

    notif_title = f"🚀 App Update Ready: JhatpatCompare v{clean_ver}"
    notif_msg = (
        f"{message.strip()} Tap to update now or choose Later."
        if message.strip()
        else f"Version v{clean_ver} is now live! Tap to update now or choose Later."
    )
    notif = DealNotification(
        title=notif_title[:140],
        message=notif_msg[:450],
        deep_link_query="__APP_UPDATE__",
        deep_link_url=apk_url[:500] if is_safe_http_url(apk_url) else "",
        category="all",
    )
    db.add(notif)
    db.commit()
    db.refresh(notif)

    tokens = [
        r.fcm_token
        for r in db.query(DevicePushToken).order_by(DevicePushToken.updated_at.desc()).limit(500).all()
    ]
    await send_app_update_fcm_push(
        tokens=tokens,
        version=clean_ver,
        title=notif_title,
        body=notif_msg,
        apk_url=apk_url,
    )
    return True


_FCM_NOTIFICATION_ICON = "ic_notification"
_FCM_NOTIFICATION_COLOR = "#0A1E3D"


def _build_fcm_android_notification(
    click_action: bool = True,
    include_defaults: bool = False,
    tag: str = "",
) -> dict[str, Any]:
    notif: dict[str, Any] = {
        "channel_id": "jhatpat_deals_channel",
        "icon": _FCM_NOTIFICATION_ICON,
        "color": _FCM_NOTIFICATION_COLOR,
        "sound": "default",
    }
    if include_defaults:
        notif["default_sound"] = True
        notif["default_vibrate_timings"] = True
    if click_action:
        notif["click_action"] = "FLUTTER_NOTIFICATION_CLICK"
    if tag:
        notif["tag"] = tag[:64]
    return notif


async def send_app_update_fcm_push(
    tokens: list[str],
    version: str,
    title: str,
    body: str,
    apk_url: str,
) -> int:
    sent = 0
    access_token, project_id = await asyncio.to_thread(_get_fcm_v1_access_token_and_project)
    if access_token and project_id:
        v1_url = f"https://fcm.googleapis.com/v1/projects/{project_id}/messages:send"
        targets = [{"token": t} for t in tokens[:200]] if tokens else [{"topic": "jhatpat_deals"}]
        async with httpx.AsyncClient(timeout=6.0) as client:
            for tgt in targets:
                v1_payload = {
                    "message": {
                        **tgt,
                        "notification": {"title": title, "body": body},
                        "data": {
                            "type": "app_update",
                            "latest_app_version": version,
                            "apk_download_url": apk_url,
                            "deep_link_query": "__APP_UPDATE__",
                            "deep_link_url": apk_url,
                            "click_action": "FLUTTER_NOTIFICATION_CLICK",
                        },
                        "android": {
                            "priority": "HIGH",
                            "notification": _build_fcm_android_notification(),
                        },
                    }
                }
                try:
                    resp = await client.post(
                        v1_url,
                        headers={"Authorization": f"Bearer {access_token}", "Content-Type": "application/json"},
                        json=v1_payload,
                    )
                    if resp.status_code in (200, 201):
                        sent += 1
                except Exception:
                    pass

    fcm_server_key = os.getenv("FCM_SERVER_KEY", "").strip()
    if sent == 0 and fcm_server_key:
        legacy_payload: dict[str, Any] = {
            "priority": "high",
            "notification": {
                "title": title,
                "body": body,
                "icon": _FCM_NOTIFICATION_ICON,
                "color": _FCM_NOTIFICATION_COLOR,
                "sound": "default",
                "android_channel_id": "jhatpat_deals_channel",
            },
            "data": {
                "type": "app_update",
                "latest_app_version": version,
                "apk_download_url": apk_url,
                "deep_link_query": "__APP_UPDATE__",
                "deep_link_url": apk_url,
                "click_action": "FLUTTER_NOTIFICATION_CLICK",
            },
        }
        if tokens:
            legacy_payload["registration_ids"] = tokens[:500]
        else:
            legacy_payload["to"] = "/topics/jhatpat_deals"
        try:
            async with httpx.AsyncClient(timeout=5.0) as client:
                resp = await client.post(
                    "https://fcm.googleapis.com/fcm/send",
                    headers={"Authorization": f"key={fcm_server_key}", "Content-Type": "application/json"},
                    json=legacy_payload,
                )
                if resp.status_code == 200:
                    sent = len(tokens) if tokens else 1
        except Exception:
            pass
    return sent


@app.get("/api/app/version")
async def get_app_version(app_mode: str = "client"):
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        auto_sync = True if cfg.auto_sync_github_releases is None else bool(cfg.auto_sync_github_releases)
        if auto_sync:
            gh = await fetch_latest_github_release_info(force=False)
            if gh and parse_semver_tuple(gh["version"]) > parse_semver_tuple(cfg.latest_app_version or "2.0.0"):
                cfg.latest_app_version = gh["version"]
                cfg.apk_download_url = gh["client_apk_url"]
                cfg.admin_apk_download_url = gh["admin_apk_url"]
                if gh.get("release_notes"):
                    cfg.update_message = gh["release_notes"][:300]
                db.commit()
                await announce_app_update_if_new(
                    db,
                    cfg,
                    cfg.latest_app_version,
                    cfg.update_message or "",
                    cfg.apk_download_url or DEFAULT_CLIENT_APK_URL,
                )

        latest_ver = (cfg.latest_app_version or "2.0.0").strip()
        client_apk = (getattr(cfg, "apk_download_url", None) or DEFAULT_CLIENT_APK_URL).strip()
        admin_apk = (getattr(cfg, "admin_apk_download_url", None) or DEFAULT_ADMIN_APK_URL).strip()
        active_apk = admin_apk if app_mode.strip().lower() == "admin" else client_apk
        return {
            "latest_app_version": latest_ver,
            "force_update": bool(cfg.force_update),
            "maintenance_mode": bool(getattr(cfg, "maintenance_mode", False)),
            "maintenance_image_url": (getattr(cfg, "maintenance_image_url", "") or "").strip(),
            "play_store_url": (cfg.play_store_url or DEFAULT_PLAY_STORE_URL).strip(),
            "apk_download_url": active_apk,
            "client_apk_download_url": client_apk,
            "admin_apk_download_url": admin_apk,
            "auto_sync_github_releases": auto_sync,
            "update_message": (cfg.update_message or "").strip()
            or "A new version of JhatpatCompare is available with faster live price comparisons and improved deals.",
        }
    finally:
        db.close()


@app.post("/api/app/version/sync")
async def sync_app_version_from_github():
    global _LAST_VERSION_SYNC_AT
    now = time.time()
    if (now - _LAST_VERSION_SYNC_AT) < 30:
        return {"status": "throttled", "message": "Version sync checked recently."}
    _LAST_VERSION_SYNC_AT = now
    gh = await fetch_latest_github_release_info(force=True)
    if not gh:
        return {"status": "no_release", "message": "No GitHub Release found yet."}

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        announced = False
        if parse_semver_tuple(gh["version"]) >= parse_semver_tuple(cfg.latest_app_version or "2.0.0"):
            cfg.latest_app_version = gh["version"]
            cfg.apk_download_url = gh["client_apk_url"]
            cfg.admin_apk_download_url = gh["admin_apk_url"]
            if gh.get("release_notes"):
                cfg.update_message = gh["release_notes"][:300]
            db.commit()
            announced = await announce_app_update_if_new(
                db,
                cfg,
                cfg.latest_app_version,
                cfg.update_message or "",
                cfg.apk_download_url or DEFAULT_CLIENT_APK_URL,
            )
        return {
            "status": "synced",
            "latest_app_version": cfg.latest_app_version,
            "apk_download_url": cfg.apk_download_url,
            "announced": announced,
        }
    finally:
        db.close()


@app.get("/api/app/download")
async def redirect_latest_apk(app_mode: str = "client"):
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        client_apk = (getattr(cfg, "apk_download_url", None) or DEFAULT_CLIENT_APK_URL).strip()
        admin_apk = (getattr(cfg, "admin_apk_download_url", None) or DEFAULT_ADMIN_APK_URL).strip()
        target = admin_apk if app_mode.strip().lower() == "admin" else client_apk
        if not is_safe_http_url(target):
            target = DEFAULT_CLIENT_APK_URL
        return RedirectResponse(url=target, status_code=302)
    finally:
        db.close()


@app.get("/api/config")
def get_app_config():
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        stores = db.query(MarketplaceStore).filter(MarketplaceStore.is_active == True).all()
        ad_payload = build_public_ad_settings_payload(cfg)
        return {
            "app_name": "JhatpatCompare",
            "maintenance_mode": bool(getattr(cfg, "maintenance_mode", False)),
            "maintenance_image_url": (getattr(cfg, "maintenance_image_url", "") or "").strip(),
            "enable_ads": ad_payload["enable_ads"],
            "ads_enabled": ad_payload["ads_enabled"],
            "admob_app_id": ad_payload["admob_app_id"],
            "admob_banner_id": ad_payload["admob_banner_id"],
            "admob_interstitial_id": ad_payload["admob_interstitial_id"],
            "admob_app_open_id": ad_payload["admob_app_open_id"],
            "app_open_cooldown_hours": 4,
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


@app.get("/api/suggestions")
def get_suggestions(q: str = "", category: str = "all"):
    clean_q = q.strip()[:120]
    raw_cat = category.strip().lower()
    clean_cat = raw_cat if raw_cat in ("all", "grocery", "fashion", "electronics", "food") else "all"
    return {
        "query": clean_q,
        "suggestions": get_product_suggestions(clean_q, clean_cat, 8),
    }


_TRENDING_FEED_CACHE: dict[str, dict[str, Any]] = {}


async def _compute_trending_payload(
    clean_pin: str,
    active_slot: str,
    detected_slot: str,
    ist_time: str,
    lat: str = "",
    lng: str = "",
) -> dict[str, Any]:
    slot_cfg = TIME_SLOTS_CONFIG[active_slot]
    db = SessionLocal()
    try:
        db.expire_all()
        cfg = db.query(AppConfig).order_by(AppConfig.id.asc()).first() or AppConfig()
        stores = db.query(MarketplaceStore).filter(MarketplaceStore.is_active == True).order_by(MarketplaceStore.id.asc()).all()
        unified_rapid_key = resolve_secret("RAPIDAPI_KEY", cfg.rapidapi_key_db)
        obs_cutoff = datetime.utcnow() - timedelta(hours=12)
        pin_obs_rows = (
            db.query(LiveObservedPrice)
            .filter(
                LiveObservedPrice.pincode == clean_pin,
                LiveObservedPrice.updated_at >= obs_cutoff,
            )
            .order_by(LiveObservedPrice.updated_at.desc())
            .limit(120)
            .all()
        )
        store_by_name_lower = {s.name.lower(): s for s in stores}

        async def build_item(chip: dict[str, str]) -> Optional[dict[str, Any]]:
            matched = find_exact_catalog_match(chip["query"])
            if not matched:
                return None

            live_rates: dict[str, tuple[float, float, str]] = {}
            is_food = matched["category"] == "food"
            if not is_food:
                try:
                    blink_hits = await asyncio.wait_for(
                        fetch_blinkit_live_items(
                            matched["search_query"],
                            clean_pin,
                            matched["category"],
                            cfg,
                            pack_hint=str(matched.get("variant") or ""),
                            lat=lat,
                            lng=lng,
                        ),
                        timeout=3.5,
                    )
                except Exception:
                    blink_hits = []
                for hit in blink_hits:
                    if not hit.get("in_stock", True) or float(hit.get("selling_price") or 0) <= 0:
                        continue
                    live_rates[hit["platform"].lower()] = (
                        float(hit["selling_price"]),
                        float(hit["mrp"]),
                        str(hit.get("image_url") or ""),
                    )

            q_key = normalize_query_text(matched["search_query"])[:150]
            for obs in pin_obs_rows:
                pkey = (obs.platform or "").strip().lower()
                if not pkey or pkey in live_rates:
                    continue
                if obs.query_key == q_key or score_live_product_match(
                    f"{obs.product_name or ''} {obs.pack_size or ''}".strip(),
                    matched["search_query"],
                    str(matched.get("variant") or ""),
                ) > 0:
                    live_rates[pkey] = (float(obs.selling_price), float(obs.mrp or obs.selling_price), "")

            live_img = next((img for (_, _, img) in live_rates.values() if is_real_product_packaging_url(img)), "")
            img_url = live_img or await resolve_dynamic_product_image(
                matched["search_query"],
                matched["category"],
                rapidapi_key=unified_rapid_key,
                fallback_visual_query=matched["image_query"],
                fast_mode=True,
            )
            cheapest_platform = ""
            cheapest_price = 0.0
            cheapest_mrp = 0.0
            cheapest_eta = "10 mins"
            cheapest_color = "#059669"
            cheapest_is_live = False
            stores_count = 0

            explicit_mrp = float(matched.get("mrp") or 0)
            for store in stores:
                skey = store.name.lower()
                if skey in live_rates:
                    selling, mrp, _ = live_rates[skey]
                    row_is_live = True
                elif store.name in matched["rates"]:
                    base_rate = matched["rates"][store.name]
                    mrp, selling = apply_catalog_price_accurate(
                        base_rate,
                        cfg,
                        store.store_markup,
                        explicit_mrp=explicit_mrp,
                    )
                    row_is_live = False
                else:
                    continue
                stores_count += 1
                if cheapest_price == 0.0 or selling < cheapest_price:
                    cheapest_price = selling
                    cheapest_mrp = mrp
                    cheapest_platform = store.name
                    cheapest_eta = store.eta_label
                    cheapest_color = store.brand_color
                    cheapest_is_live = row_is_live

            for pkey, (selling, mrp, _) in live_rates.items():
                st = store_by_name_lower.get(pkey)
                if not st or st.name in matched["rates"]:
                    continue
                stores_count += 1
                if cheapest_price == 0.0 or selling < cheapest_price:
                    cheapest_price = selling
                    cheapest_mrp = mrp
                    cheapest_platform = st.name
                    cheapest_eta = st.eta_label
                    cheapest_color = st.brand_color
                    cheapest_is_live = True

            if stores_count == 0:
                return None

            return {
                "label": chip["label"],
                "query": matched["search_query"],
                "product_name": matched["title"],
                "category": matched["category"],
                "image_url": img_url,
                "cheapest_platform": cheapest_platform,
                "cheapest_price": cheapest_price,
                "mrp": cheapest_mrp,
                "savings": round(max(0.0, cheapest_mrp - cheapest_price), 2),
                "delivery_time": cheapest_eta,
                "brand_color": cheapest_color,
                "stores_count": stores_count,
                "is_live_price": cheapest_is_live,
            }

        raw_items = await asyncio.gather(*(build_item(c) for c in slot_cfg["chips"]), return_exceptions=True)
        items = [it for it in raw_items if isinstance(it, dict)]
        payload = {
            "slot": active_slot,
            "detected_slot": detected_slot,
            "label": slot_cfg["label"],
            "headline": slot_cfg["headline"].replace("{pincode}", clean_pin),
            "subheadline": slot_cfg["subheadline"],
            "ist_time": ist_time,
            "pincode": clean_pin,
            "default_query": slot_cfg["default_query"],
            "chips": slot_cfg["chips"],
            "items": items,
        }
        return payload
    finally:
        db.close()


async def _bg_refresh_swr_trending(
    swr_key: str,
    clean_pin: str,
    active_slot: str,
    detected_slot: str,
    ist_time: str,
    lat: str,
    lng: str,
) -> None:
    if swr_key in _SWR_REFRESHING_KEYS:
        return
    _SWR_REFRESHING_KEYS.add(swr_key)
    try:
        fresh = await _compute_trending_payload(clean_pin, active_slot, detected_slot, ist_time, lat, lng)
        _swr_cache_set(swr_key, fresh)
    except Exception:
        pass
    finally:
        _SWR_REFRESHING_KEYS.discard(swr_key)


@app.get("/api/trending-feed")
async def get_trending_feed(
    pincode: str = "482001",
    slot: str = "auto",
    lat: str = "",
    lng: str = "",
):
    clean_pin = pincode.strip() if PINCODE_PATTERN.match(pincode.strip()) else "482001"
    detected_slot, ist_time = get_ist_time_context()
    clean_slot = slot.strip().lower()
    active_slot = clean_slot if clean_slot in TIME_SLOTS_CONFIG else detected_slot
    swr_key = f"trending::{active_slot}::{clean_pin}"

    cached_payload, is_stale = _swr_cache_get(swr_key, fresh_ttl=900.0, stale_ttl=7200.0)
    if cached_payload is not None:
        cached_payload["ist_time"] = ist_time
        if is_stale:
            asyncio.create_task(
                _bg_refresh_swr_trending(swr_key, clean_pin, active_slot, detected_slot, ist_time, lat, lng)
            )
        return cached_payload

    payload = await _compute_trending_payload(clean_pin, active_slot, detected_slot, ist_time, lat, lng)
    _swr_cache_set(swr_key, payload)
    return payload


@app.get("/api/compare")
@app.get("/api/search")
async def compare_products(
    request: Request,
    q: str = "",
    pincode: str = "482001",
    category: str = "all",
    preferred_store: str = "",
    lat: str = "",
    lng: str = "",
    device_id: str = "",
):
    current_slot, _ = get_ist_time_context()
    extracted_q, _ = extract_shared_product_query_sync(q)
    clean_q = (extracted_q or q.strip())[:120] or TIME_SLOTS_CONFIG[current_slot]["default_query"]
    clean_pin = pincode.strip() if PINCODE_PATTERN.match(pincode.strip()) else "482001"
    raw_cat = category.strip().lower()
    clean_cat = raw_cat if raw_cat in ("all", "grocery", "fashion", "electronics", "food") else "all"
    clean_preferred = preferred_store.strip()[:40]


    db = SessionLocal()
    try:
        db.expire_all()
        cfg = db.query(AppConfig).order_by(AppConfig.id.asc()).first()
        cuelinks_wrapped = bool(_resolve_cuelinks_pub_id(cfg))
        authed_user = resolve_authenticated_user_py(request, db)
        if not clean_preferred and authed_user and authed_user.preferred_store:
            clean_preferred = authed_user.preferred_store
        if authed_user:
            authed_user.total_searches = (authed_user.total_searches or 0) + 1
            authed_user.last_active_at = datetime.utcnow()
            db.commit()
        elif device_id and DEVICE_ID_PATTERN.match(device_id.strip()):
            u_dev = db.query(UserWallet).filter(UserWallet.device_id == device_id.strip()).first()
            if u_dev:
                u_dev.total_searches = (u_dev.total_searches or 0) + 1
                u_dev.last_active_at = datetime.utcnow()
                if not clean_preferred and u_dev.preferred_store:
                    clean_preferred = u_dev.preferred_store
                db.commit()

        # Immediately reject invalid/gibberish/non-product words (e.g. "aadhaar") — NEVER invent fake prices
        if is_invalid_product_query(clean_q):
            return {
                "query": clean_q,
                "pincode": clean_pin,
                "category": clean_cat,
                "cuelinks_wrapped": cuelinks_wrapped,
                "no_exact_match": True,
                "message": NO_EXACT_MATCH_MESSAGE,
                "suggested_products": [],
                "results": [],
            }

        unified_rapid_key = resolve_secret("RAPIDAPI_KEY", cfg.rapidapi_key_db)
        effective_food = clean_cat == "food" or (clean_cat == "all" and is_food_query(clean_q))

        # Dedicated Food & Dining Comparison (Swiggy vs Zomato via live RapidAPI — ZERO fake dish prices!)
        if effective_food:
            food_stores = (
                db.query(MarketplaceStore)
                .filter(MarketplaceStore.is_active == True, MarketplaceStore.category == "food")
                .all()
            )
            food_tasks = []
            if cfg.enable_rapidapi_scraper and unified_rapid_key:
                food_tasks.append(fetch_rapidapi_food_listings(unified_rapid_key, clean_q, clean_pin, cfg))
            for store in food_stores:
                store_key = resolve_secret(f"STORE_KEY_{store.name.upper().replace(' ', '_')}", store.override_api_key_db)
                if store.override_api_url and (store_key or unified_rapid_key):
                    food_tasks.append(
                        fetch_single_food_platform_rapidapi(
                            store.name,
                            store.override_api_url,
                            store_key or unified_rapid_key,
                            clean_q,
                            clean_pin,
                            cfg,
                        )
                    )
            food_results: list[dict[str, Any]] = []
            if food_tasks:
                for batch in await asyncio.gather(*food_tasks, return_exceptions=True):
                    if isinstance(batch, list):
                        food_results.extend(batch)

            food_results.sort(key=lambda item: item["selling_price"])
            if food_results:
                highest = max(r["selling_price"] for r in food_results)
                cheapest = food_results[0]
                cheapest["is_cheapest"] = True
                cheapest["cheapest_save_amount"] = round(max(cheapest["savings"], highest - cheapest["selling_price"]), 2)
                for item in food_results[1:]:
                    item["is_cheapest"] = False
                    item["cheapest_save_amount"] = item["savings"]

            matched_food = food_results[0]["product_name"] if food_results else clean_q
            record_user_activity_log_py(
                db,
                user=authed_user,
                device_id=device_id,
                event_type="search",
                query=clean_q,
                matched_product=str(matched_food or "")[:200],
                pincode=clean_pin,
            )
            return {
                "query": clean_q,
                "matched_product": matched_food,
                "canonical_image_url": food_results[0]["image_url"] if food_results else None,
                "pincode": clean_pin,
                "category": "food",
                "cuelinks_wrapped": cuelinks_wrapped,
                "price_note": LIVE_STORE_PRICE_NOTE,
                "cache_ttl_seconds": 180,
                "no_exact_match": False,
                "message": (
                    None
                    if food_results
                    else "Live restaurant prices vary by street. Tap Quick Checkout links below to check exact live pricing on Swiggy & Zomato."
                ),
                "food_quick_links": build_food_quick_links(clean_q, cfg),
                "suggested_products": [],
                "active_coupons": get_active_coupons_list(db, ["Swiggy", "Zomato"]),
                "results": food_results,
            }

        query_stores = db.query(MarketplaceStore).filter(MarketplaceStore.is_active == True)
        if clean_cat != "all":
            query_stores = query_stores.filter(MarketplaceStore.category == clean_cat)
        else:
            query_stores = query_stores.filter(MarketplaceStore.category != "food")
        stores = query_stores.order_by(MarketplaceStore.id.asc()).all()

        results: list[dict[str, Any]] = []
        matched_seed = find_exact_catalog_match(clean_q)
        inferred_cat = detect_query_category(clean_q, clean_cat)
        pack_hint = str(matched_seed.get("variant") or "") if matched_seed else ""

        # Concurrent Direct Live Fetchers + RapidAPI Endpoints + Per-Store Overrides
        concurrent_tasks = []
        if clean_cat in ("all", "grocery", "electronics") and inferred_cat in ("grocery", "electronics", "all"):
            concurrent_tasks.append(
                fetch_blinkit_live_items(clean_q, clean_pin, clean_cat, cfg, pack_hint=pack_hint, lat=lat, lng=lng)
            )
        if (
            clean_cat in ("all", "electronics", "fashion")
            or inferred_cat in ("electronics", "fashion")
            or not matched_seed
            or (matched_seed and "Flipkart" in matched_seed.get("rates", {}))
        ) and not is_food_query(clean_q):
            concurrent_tasks.append(
                fetch_flipkart_live_items(clean_q, clean_cat, cfg, pack_hint=pack_hint)
            )
        if (
            clean_cat in ("electronics", "fashion", "all")
            or (matched_seed and "Amazon" in matched_seed.get("rates", {}))
        ) and not is_food_query(clean_q):
            concurrent_tasks.append(
                fetch_amazon_live_items(clean_q, clean_cat, cfg, pack_hint=pack_hint)
            )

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
                concurrent_tasks.append(fetch_rapidapi_items(url, unified_rapid_key, clean_q, clean_pin, cat_name, cfg))

        for store in stores:
            store_key = resolve_secret(f"STORE_KEY_{store.name.upper().replace(' ', '_')}", store.override_api_key_db)
            if store.override_api_url and (store_key or unified_rapid_key):
                concurrent_tasks.append(
                    fetch_rapidapi_items(
                        store.override_api_url,
                        store_key or unified_rapid_key,
                        clean_q,
                        clean_pin,
                        store.category,
                        cfg,
                    )
                )

        if concurrent_tasks:
            live_batches = await _run_tasks_with_deadline(concurrent_tasks, per_task_timeout=4.2)
            for batch in live_batches:
                if isinstance(batch, list):
                    results.extend(batch)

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
                                if title_matches_query_meaningfully(name, clean_q) and price > 0:
                                    mrp, selling = apply_catalog_price_accurate(price, cfg)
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
                                            "is_live_price": True,
                                        }
                                    )
            except Exception:
                pass

        for item in results:
            if "is_live_price" not in item:
                item["is_live_price"] = True

        # 3.5 Merge Recent On-Device / Checkout-Verified Live Observed Store Prices
        observed_map = get_fresh_observed_prices(db, clean_pin, clean_q, pack_hint=pack_hint, max_age_hours=12)
        if observed_map:
            all_active_stores = db.query(MarketplaceStore).filter(MarketplaceStore.is_active == True).all()
            store_by_low = {s.name.lower(): s for s in all_active_stores}
            recent_obs_cutoff = datetime.utcnow() - timedelta(hours=2)
            for pkey, obs in observed_map.items():
                st = store_by_low.get(pkey)
                if not st:
                    continue
                if clean_cat != "all" and st.category != clean_cat and st.category != "all":
                    continue
                existing_row = next((r for r in results if str(r.get("platform", "")).lower() == pkey), None)
                obs_mrp = float(round(max(float(obs.selling_price), float(obs.mrp or obs.selling_price)), 2))
                obs_sell = float(round(float(obs.selling_price), 2))
                if existing_row:
                    # Never overwrite direct server-side live store API prices (live_blinkit, live_flipkart, rapidapi)
                    if existing_row.get("source") not in ("live_blinkit", "live_flipkart", "rapidapi", "custom_feed"):
                        existing_row["selling_price"] = obs_sell
                        existing_row["mrp"] = obs_mrp
                        existing_row["savings"] = float(max(0, round(obs_mrp - obs_sell)))
                        if obs.pack_size:
                            existing_row["pack_size"] = obs.pack_size
                        if obs.product_name:
                            existing_row["product_name"] = obs.product_name
                        if obs.direct_url and is_safe_http_url(obs.direct_url):
                            existing_row["affiliate_url"] = wrap_cuelinks_affiliate_url(obs.direct_url, cfg)
                        existing_row["source"] = "live_observed"
                        existing_row["is_live_price"] = True
                else:
                    direct_store_url = (
                        obs.direct_url
                        if obs.direct_url and is_safe_http_url(obs.direct_url)
                        else build_store_search_url(
                            st,
                            matched_seed["search_query"] if matched_seed else clean_q,
                            clean_pin,
                        )
                    )
                    obs_img = ""
                    if matched_seed:
                        obs_img = await resolve_dynamic_product_image(
                            matched_seed["title"] or matched_seed["search_query"],
                            matched_seed["category"],
                            rapidapi_key=unified_rapid_key,
                            fallback_visual_query=matched_seed["image_query"],
                        )
                    results.append(
                        {
                            "platform": st.name,
                            "category": matched_seed["category"] if matched_seed else st.category,
                            "product_name": obs.product_name or (matched_seed["title"] if matched_seed else clean_q),
                            "pack_size": obs.pack_size or pack_hint or extract_pack_size_label(clean_q, "1 Pack"),
                            "image_url": obs_img,
                            "mrp": obs_mrp,
                            "selling_price": obs_sell,
                            "savings": float(max(0, round(obs_mrp - obs_sell))),
                            "affiliate_url": wrap_cuelinks_affiliate_url(direct_store_url, cfg),
                            "delivery_time": st.eta_label,
                            "brand_color": st.brand_color,
                            "source": "live_observed",
                            "is_live_price": True,
                        }
                    )

        # 4. Exact Verified Variant Catalog Match Fallback (accurate MRP + Dec 2026 baseline where no live API available)
        if matched_seed:
            existing_platforms = {str(r.get("platform", "")).lower() for r in results}
            rapid_primary_image = next(
                (
                    str(r.get("image_url") or "")
                    for r in results
                    if r.get("is_live_price") and is_real_product_packaging_url(str(r.get("image_url") or ""))
                ),
                "",
            )
            dynamic_img_for_product = rapid_primary_image or await resolve_dynamic_product_image(
                matched_seed["title"] or matched_seed["search_query"],
                matched_seed["category"],
                rapidapi_key=unified_rapid_key,
                fallback_visual_query=matched_seed["image_query"],
            )

            candidate_stores = (
                stores
                if any(s.name in matched_seed["rates"] for s in stores)
                else db.query(MarketplaceStore).filter(MarketplaceStore.is_active == True).order_by(MarketplaceStore.id.asc()).all()
            )
            explicit_mrp = float(matched_seed.get("mrp") or 0)
            for store in candidate_stores:
                if store.name not in matched_seed["rates"]:
                    continue
                if store.name.lower() in existing_platforms:
                    continue

                base_rate = matched_seed["rates"][store.name]
                mrp, selling = apply_catalog_price_accurate(
                    base_rate,
                    cfg,
                    store.store_markup,
                    explicit_mrp=explicit_mrp,
                )
                direct_store_url = build_store_search_url(store, matched_seed["search_query"], clean_pin)
                affiliate_url = wrap_cuelinks_affiliate_url(direct_store_url, cfg)

                results.append(
                    {
                        "platform": store.name,
                        "category": matched_seed["category"],
                        "product_name": matched_seed["title"],
                        "pack_size": matched_seed.get("variant") or extract_pack_size_label(matched_seed["title"], "1 Pack"),
                        "image_url": dynamic_img_for_product,
                        "mrp": mrp,
                        "selling_price": selling,
                        "savings": float(max(0, round(mrp - selling))),
                        "affiliate_url": affiliate_url,
                        "delivery_time": store.eta_label,
                        "brand_color": store.brand_color,
                        "source": "catalog",
                        "is_live_price": False,
                        "in_stock": True,
                        "availability_status": "IN_STOCK",
                    }
                )

        for r in results:
            if "in_stock" not in r:
                r["in_stock"] = True
            if "availability_status" not in r:
                r["availability_status"] = "IN_STOCK" if r["in_stock"] else "NOTIFY_ME"

        # Strict variant pack filter + cross-store median outlier guard (>45% deviation rejected)
        strict_pack_ref = matched_seed["title"] if matched_seed else clean_q
        results = [
            r
            for r in results
            if pack_size_matches_query(
                f"{r.get('product_name') or ''} {r.get('pack_size') or ''}".strip(),
                strict_pack_ref,
            )
            and str(r.get("platform") or "").strip().lower() != "live store"
        ]
        in_stock_live_prices = sorted(
            float(r["selling_price"])
            for r in results
            if r.get("in_stock", True) and r.get("is_live_price") and float(r.get("selling_price") or 0) > 0
        )
        all_pos_prices = sorted(
            float(r["selling_price"])
            for r in results
            if r.get("in_stock", True) and float(r.get("selling_price") or 0) > 0
        )
        outlier_basis = in_stock_live_prices if len(in_stock_live_prices) >= 3 else all_pos_prices
        if len(outlier_basis) >= 3:
            median_price = outlier_basis[len(outlier_basis) // 2]
            if median_price > 0:
                filtered_outliers = [
                    r
                    for r in results
                    if not (
                        r.get("in_stock", True)
                        and float(r.get("selling_price") or 0) > 0
                        and (
                            float(r["selling_price"]) < median_price * 0.55
                            or float(r["selling_price"]) > median_price * 1.45
                        )
                    )
                ]
                if filtered_outliers:
                    results = filtered_outliers
        for r in results:
            sell_f = float(r.get("selling_price") or 0)
            mrp_f = float(r.get("mrp") or 0)
            if sell_f > 0 and mrp_f > sell_f * 2.2:
                r["mrp"] = sell_f
                r["savings"] = 0.0

        # Deduplicate per store platform (keep highest-trust / best-priced entry once per store)
        _src_rank = {
            "live_blinkit": 4,
            "live_flipkart": 4,
            "live_amazon": 4,
            "custom_feed": 4,
            "live_observed": 3,
            "rapidapi": 2,
            "catalog": 1,
        }
        deduped_by_store: dict[str, dict[str, Any]] = {}
        for r in results:
            pkey = str(r.get("platform") or "").strip().lower()
            if not pkey:
                continue
            existing = deduped_by_store.get(pkey)
            if existing is None:
                deduped_by_store[pkey] = r
                continue
            r_pri = (_src_rank.get(str(r.get("source") or "").lower(), 0), 1 if r.get("in_stock", True) else 0, -float(r.get("selling_price") or 99999999.0))
            e_pri = (_src_rank.get(str(existing.get("source") or "").lower(), 0), 1 if existing.get("in_stock", True) else 0, -float(existing.get("selling_price") or 99999999.0))
            if r_pri > e_pri:
                deduped_by_store[pkey] = r
        results = list(deduped_by_store.values())

        results.sort(
            key=lambda item: (
                0 if item.get("in_stock", True) else 1,
                item["selling_price"] if (item.get("selling_price") or 0) > 0 else 99999999.0,
            )
        )
        live_verified_row = next(
            (
                r
                for r in results
                if r.get("in_stock", True)
                and (r.get("selling_price") or 0) > 0
                and r.get("source") in ("live_blinkit", "live_flipkart", "live_observed")
                and str(r.get("pack_size") or "").strip()
            ),
            None,
        )
        canonical_title = (
            str(live_verified_row.get("product_name") or "").strip()
            if live_verified_row and str(live_verified_row.get("product_name") or "").strip()
            else (matched_seed["title"] if matched_seed else (results[0]["product_name"] if results else clean_q))
        )
        canonical_pack_size = (
            str(live_verified_row.get("pack_size") or "").strip()
            if live_verified_row
            else (
                (matched_seed.get("variant") if matched_seed else "")
                or extract_pack_size_label(str(canonical_title), extract_pack_size_label(clean_q, "1 Pack"))
            )
        )
        canonical_lock_key = build_canonical_image_lock_key(str(canonical_title), str(canonical_pack_size))
        canonical_image = LOCKED_CANONICAL_IMAGE_CACHE.get(canonical_lock_key, "")
        preferred_store_image_used = False
        if results:
            # Smart Locked Canonical Image Priority across every store row
            if not canonical_image and clean_preferred:
                pref_row = next(
                    (
                        r
                        for r in results
                        if str(r.get("platform", "")).lower() == clean_preferred.lower()
                        and is_real_product_packaging_url(str(r.get("image_url") or ""))
                    ),
                    None,
                )
                if pref_row:
                    canonical_image = str(pref_row["image_url"])
                    preferred_store_image_used = True
            if not canonical_image:
                best_live = next(
                    (
                        r
                        for r in results
                        if r.get("is_live_price") and is_real_product_packaging_url(str(r.get("image_url") or ""))
                    ),
                    None,
                )
                if best_live:
                    canonical_image = str(best_live["image_url"])
            if not canonical_image:
                first_real = next(
                    (r for r in results if is_real_product_packaging_url(str(r.get("image_url") or ""))),
                    None,
                )
                if first_real:
                    canonical_image = str(first_real["image_url"])
            if not canonical_image:
                first_valid = next(
                    (r for r in results if is_usable_product_image_or_badge(str(r.get("image_url") or ""))),
                    None,
                )
                canonical_image = str(first_valid["image_url"]) if first_valid else build_branded_initials_badge_url(clean_q)

            if canonical_image and is_real_product_packaging_url(canonical_image):
                LOCKED_CANONICAL_IMAGE_CACHE[canonical_lock_key] = canonical_image

            in_stock_prices = [
                r["selling_price"]
                for r in results
                if r.get("in_stock", True) and (r.get("selling_price") or 0) > 0
            ]
            highest = max(in_stock_prices) if in_stock_prices else max(r["selling_price"] for r in results)
            cheapest = results[0]
            cheapest_available = bool(cheapest.get("in_stock", True)) and (cheapest.get("selling_price") or 0) > 0
            cheapest["is_cheapest"] = cheapest_available
            cheapest["cheapest_save_amount"] = (
                float(max(cheapest["savings"], round(highest - cheapest["selling_price"])))
                if cheapest_available
                else 0.0
            )
            for idx, item in enumerate(results):
                if idx > 0:
                    item["is_cheapest"] = False
                    item["cheapest_save_amount"] = item["savings"]
                if canonical_image:
                    item["image_url"] = canonical_image
                    item["canonical_image_url"] = canonical_image
                if not item.get("pack_size"):
                    item["pack_size"] = canonical_pack_size
                item["direct_product_url"] = str(item.get("affiliate_url") or "")
                item["single_product_page_url"] = build_single_product_direct_page_url(
                    platform=str(item.get("platform") or "Store"),
                    title=str(item.get("product_name") or canonical_title),
                    pack_size=str(item.get("pack_size") or canonical_pack_size),
                    selling_price=float(item.get("selling_price") or 0),
                    mrp=float(item.get("mrp") or 0),
                    image_url=str(item.get("image_url") or canonical_image),
                    delivery_time=str(item.get("delivery_time") or "10-15 mins"),
                    brand_color=str(item.get("brand_color") or "#0A1E3D"),
                    pincode=clean_pin,
                    target_url=str(item.get("affiliate_url") or ""),
                )
                item["is_preferred_store"] = bool(
                    clean_preferred and str(item.get("platform", "")).lower() == clean_preferred.lower()
                )
                item["is_live_price"] = bool(
                    item.get("is_live_price")
                    or item.get("source") in ("rapidapi", "live_blinkit", "live_flipkart", "live_observed", "custom_feed")
                )
                item["price_source"] = "live" if item["is_live_price"] else "catalog"

        no_exact_match = len(results) == 0
        live_stores_count = sum(1 for r in results if r.get("is_live_price"))
        matched_title = matched_seed["title"] if matched_seed else (results[0]["product_name"] if results else None)
        record_user_activity_log_py(
            db,
            user=authed_user,
            device_id=device_id,
            event_type="search",
            query=clean_q,
            matched_product=str(matched_title or "")[:200],
            pincode=clean_pin,
        )
        return {
            "query": clean_q,
            "matched_product": matched_title,
            "pack_size": canonical_pack_size,
            "canonical_image_url": canonical_image,
            "preferred_store": clean_preferred,
            "preferred_store_image_used": preferred_store_image_used,
            "pincode": clean_pin,
            "category": inferred_cat if clean_cat == "all" else clean_cat,
            "cuelinks_wrapped": cuelinks_wrapped,
            "live_stores_count": live_stores_count,
            "price_note": (
                LIVE_STORE_PRICE_NOTE
                if live_stores_count > 0
                else "Catalog estimate • Live store rate updates on open"
            ),
            "cache_ttl_seconds": 180,
            "no_exact_match": no_exact_match,
            "message": NO_EXACT_MATCH_MESSAGE if no_exact_match else None,
            "suggested_products": get_product_suggestions(clean_q, clean_cat, 6) if no_exact_match else [],
            "active_coupons": get_active_coupons_list(
                db, [r["platform"] for r in results] if results else None
            ),
            "results": results,
        }
    finally:
        db.close()


@app.get("/api/direct-buy", response_class=HTMLResponse)
def single_product_direct_buy_page(
    platform: str = "Store",
    title: str = "Verified Single Product",
    pack_size: str = "1 Pack",
    price: float = 99.0,
    mrp: float = 115.0,
    image: str = "",
    eta: str = "10–15 mins",
    color: str = "#0A1E3D",
    pincode: str = "482001",
    target: str = "",
):
    import html as html_lib

    p_clean = html_lib.escape(platform.strip()[:60] or "Store")
    t_clean = html_lib.escape(title.strip()[:140] or "Verified Single Product")
    pk_clean = html_lib.escape(pack_size.strip()[:40] or "1 Pack")
    eta_clean = html_lib.escape(eta.strip()[:40] or "10–15 mins")
    pin_clean = html_lib.escape(pincode.strip()[:10] or "482001")
    price_int = max(1, int(round(price)))
    mrp_int = max(price_int, int(round(mrp)))
    save_int = max(0, mrp_int - price_int)
    save_pct = max(1, int(round((save_int / mrp_int) * 100))) if mrp_int > 0 else 10
    safe_img = html_lib.escape(image.strip()) if (is_safe_http_url(image.strip()) or image.strip().startswith("data:image/")) else ""
    safe_target = (
        html_lib.escape(target.strip())
        if (is_safe_http_url(target.strip()) and not _is_google_redirect_or_serp(target.strip()))
        else html_lib.escape(build_store_search_url_by_name(platform, title, pincode))
    )
    img_block = f'<div class="img-box"><img src="{safe_img}" alt="{t_clean}" /></div>' if safe_img else ""

    return HTMLResponse(
        content=f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no" />
  <title>{t_clean} — ₹{price_int} on {p_clean}</title>
  <style>
    * {{ box-sizing: border-box; margin: 0; padding: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }}
    body {{ background: #F4F7FA; color: #0A1E3D; min-height: 100vh; display: flex; flex-direction: column; padding-bottom: 96px; }}
    .topbar {{ background: #0A1E3D; color: #fff; padding: 14px 16px; display: flex; align-items: center; justify-content: space-between; box-shadow: 0 4px 14px rgba(10,30,61,0.18); }}
    .topbar-title {{ font-size: 15px; font-weight: 800; display: flex; align-items: center; gap: 8px; }}
    .badge-verified {{ background: #F7C948; color: #0A1E3D; font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; }}
    .container {{ max-width: 480px; width: 100%; margin: 16px auto; padding: 0 14px; flex: 1; }}
    .card {{ background: #fff; border-radius: 24px; padding: 20px; box-shadow: 0 8px 28px rgba(10,30,61,0.07); border: 1px solid #E2E8F0; }}
    .store-pill {{ display: inline-flex; align-items: center; gap: 6px; background: #FFFDF2; border: 1px solid #F7D774; color: #0A1E3D; font-size: 12px; font-weight: 800; padding: 5px 12px; border-radius: 999px; margin-bottom: 14px; }}
    .img-box {{ width: 170px; height: 170px; margin: 0 auto 16px; border-radius: 20px; border: 1px solid #E2E8F0; background: #fff; padding: 12px; display: flex; align-items: center; justify-content: center; }}
    .img-box img {{ max-width: 100%; max-height: 100%; object-fit: contain; }}
    .prod-title {{ font-size: 19px; font-weight: 800; color: #0A1E3D; line-height: 1.3; text-align: center; margin-bottom: 10px; }}
    .pack-badge {{ display: inline-block; background: #F1F5F9; color: #334155; font-size: 12px; font-weight: 800; padding: 4px 12px; border-radius: 8px; margin-bottom: 16px; }}
    .price-box {{ background: #ECFDF5; border: 1.5px solid #6EE7B7; border-radius: 18px; padding: 14px 16px; display: flex; align-items: center; justify-content: space-between; margin-bottom: 16px; }}
    .price-main {{ font-size: 28px; font-weight: 900; color: #047857; }}
    .price-mrp {{ font-size: 13px; color: #64748B; text-decoration: line-through; margin-left: 6px; font-weight: 600; }}
    .save-tag {{ background: #047857; color: #fff; font-size: 12px; font-weight: 800; padding: 5px 10px; border-radius: 999px; }}
    .meta-grid {{ display: grid; grid-template-columns: 1fr 1fr; gap: 10px; margin-bottom: 14px; }}
    .meta-item {{ background: #F8FAFC; border: 1px solid #E2E8F0; border-radius: 12px; padding: 10px 12px; }}
    .meta-label {{ font-size: 11px; color: #64748B; font-weight: 600; }}
    .meta-val {{ font-size: 13px; color: #0A1E3D; font-weight: 800; margin-top: 2px; }}
    .notice {{ font-size: 12px; color: #475569; background: #FFFBEB; border: 1px solid #FDE68A; border-radius: 12px; padding: 10px 12px; line-height: 1.45; }}
    .bottom-bar {{ position: fixed; bottom: 0; left: 0; right: 0; background: #fff; border-top: 1px solid #E2E8F0; padding: 12px 16px; box-shadow: 0 -6px 20px rgba(10,30,61,0.08); display: flex; align-items: center; justify-content: center; z-index: 50; }}
    .buy-btn {{ max-width: 480px; width: 100%; background: #0A1E3D; color: #F7C948; text-decoration: none; height: 52px; border-radius: 16px; font-size: 16px; font-weight: 900; display: flex; align-items: center; justify-content: center; gap: 8px; box-shadow: 0 6px 16px rgba(10,30,61,0.25); }}
  </style>
</head>
<body>
  <div class="topbar">
    <div class="topbar-title">⚡ Jhatpat Exact Product Match</div>
    <span class="badge-verified">100% Same Rate</span>
  </div>
  <div class="container">
    <div class="card">
      <div style="text-align:center;">
        <div class="store-pill">✓ Selected Store: {p_clean} • {eta_clean}</div>
      </div>
      {img_block}
      <h1 class="prod-title">{t_clean}</h1>
      <div style="text-align:center;">
        <span class="pack-badge">Exact Pack Size: {pk_clean} (Single Unit)</span>
      </div>
      <div class="price-box">
        <div>
          <div style="font-size:11px;font-weight:700;color:#047857;text-transform:uppercase;">Matched Store Rate</div>
          <div>
            <span class="price-main">₹{price_int}</span>
            <span class="price-mrp">MRP ₹{mrp_int}</span>
          </div>
        </div>
        <span class="save-tag">Save ₹{save_int} ({save_pct}% OFF)</span>
      </div>
      <div class="meta-grid">
        <div class="meta-item">
          <div class="meta-label">Delivery Speed</div>
          <div class="meta-val">{eta_clean}</div>
        </div>
        <div class="meta-item">
          <div class="meta-label">Delivery Pincode</div>
          <div class="meta-val">{pin_clean}</div>
        </div>
      </div>
      <div class="notice">
        <strong>Only This Exact Product:</strong> Tap <strong>"Buy Now on {p_clean}"</strong> below to open this exact <strong>{pk_clean}</strong> pack at <strong>₹{price_int}</strong> without multi-pack confusion.
      </div>
    </div>
  </div>
  <div class="bottom-bar">
    <a class="buy-btn" href="{safe_target}">
      <span>Buy Now on {p_clean} • ₹{price_int}</span>
      <span>→</span>
    </a>
  </div>
</body>
</html>"""
    )


# ---------------------------------------------------------------------------
# Smart Basket, AI List Scanner, Barcode, GPS Geocode, Notifications, Coupons, Scratch Card & Savings
# ---------------------------------------------------------------------------
@app.post("/api/basket/compare")
async def compare_smart_basket(request: Request):
    body = await request.json()
    raw_items = body.get("items") if isinstance(body.get("items"), list) else []
    raw_pin = str(body.get("pincode") or "482001").strip()
    clean_pin = raw_pin if PINCODE_PATTERN.match(raw_pin) else "482001"
    raw_lat = body.get("lat")
    raw_lng = body.get("lng")
    device_id = str(body.get("device_id") or "").strip()

    cleaned_items: list[dict[str, Any]] = []
    for entry in raw_items[:25]:
        if isinstance(entry, str):
            name = entry.strip()[:120]
            qty = 1
        elif isinstance(entry, dict):
            name = str(entry.get("name") or entry.get("query") or "").strip()[:120]
            try:
                qty = max(1, min(20, int(entry.get("qty") or 1)))
            except Exception:
                qty = 1
        else:
            continue
        if name:
            cleaned_items.append({"name": name, "qty": qty})

    if not cleaned_items:
        raise HTTPException(status_code=400, detail="Please add at least one item to your Smart Basket.")

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        if DEVICE_ID_PATTERN.match(device_id):
            u = db.query(UserWallet).filter(UserWallet.device_id == device_id).first()
            if u:
                u.last_basket_json = json.dumps(cleaned_items)
                db.commit()

        target_names = {"blinkit", "zepto", "flipkart minutes", "bigbasket", "instamart", "swiggy", "zomato"}
        all_stores = [
            s
            for s in db.query(MarketplaceStore).filter(MarketplaceStore.is_active == True).order_by(MarketplaceStore.id.asc()).all()
            if s.name.lower() in target_names
        ]
        unified_rapid_key = resolve_secret("RAPIDAPI_KEY", cfg.rapidapi_key_db)
        store_buckets: dict[str, dict[str, Any]] = {
            s.name: {"store": s, "items": [], "total_price": 0.0, "matched_count": 0}
            for s in all_stores
        }
        unmatched: list[str] = []

        basket_seeds = [find_exact_catalog_match(it["name"]) for it in cleaned_items]
        blinkit_live_batches = await asyncio.gather(
            *(
                fetch_blinkit_live_items(
                    seed["search_query"] if seed else it["name"],
                    clean_pin,
                    "grocery",
                    cfg,
                    pack_hint=str(seed.get("variant") or "") if seed else "",
                    lat=raw_lat,
                    lng=raw_lng,
                )
                if not is_food_query(it["name"])
                else asyncio.sleep(0, result=[])
                for it, seed in zip(cleaned_items, basket_seeds)
            ),
            return_exceptions=True,
        )

        food_live_batches = await asyncio.gather(
            *(
                fetch_rapidapi_food_listings(unified_rapid_key, it["name"], clean_pin, cfg)
                if (is_food_query(it["name"]) and cfg.enable_rapidapi_scraper and unified_rapid_key)
                else asyncio.sleep(0, result=[])
                for it in cleaned_items
            ),
            return_exceptions=True,
        )

        for idx, item in enumerate(cleaned_items):
            matched_any = False
            matched_seed = basket_seeds[idx]
            pack_hint = str(matched_seed.get("variant") or "") if matched_seed else ""

            live_food = food_live_batches[idx] if idx < len(food_live_batches) and isinstance(food_live_batches[idx], list) else []
            if live_food:
                best_by_plat: dict[str, dict[str, Any]] = {}
                for f in live_food:
                    cur = best_by_plat.get(f["platform"])
                    if not cur or f["selling_price"] < cur["selling_price"]:
                        best_by_plat[f["platform"]] = f
                for plat_name, bucket in store_buckets.items():
                    hit = best_by_plat.get(plat_name)
                    if hit:
                        matched_any = True
                        line_total = round(hit["selling_price"] * item["qty"], 2)
                        bucket["items"].append({
                            "name": item["name"],
                            "matched_title": hit["product_name"],
                            "qty": item["qty"],
                            "unit_price": hit["selling_price"],
                            "line_total": line_total,
                            "available": True,
                            "is_live_price": True,
                        })
                        bucket["total_price"] = round(bucket["total_price"] + line_total, 2)
                        bucket["matched_count"] += 1

            obs_map = get_fresh_observed_prices(
                db,
                clean_pin,
                matched_seed["search_query"] if matched_seed else item["name"],
                pack_hint=pack_hint,
                max_age_hours=12,
            )
            recent_obs_cutoff = datetime.utcnow() - timedelta(hours=2)
            live_unit_by_plat: dict[str, tuple[float, str]] = {}

            live_batch = blinkit_live_batches[idx] if idx < len(blinkit_live_batches) else []
            if isinstance(live_batch, list):
                for hit in live_batch:
                    if not hit.get("in_stock", True) or float(hit.get("selling_price") or 0) <= 0:
                        continue
                    live_unit_by_plat[hit["platform"].lower()] = (
                        float(hit["selling_price"]),
                        str(hit.get("product_name") or item["name"]),
                    )
            for pkey, obs in obs_map.items():
                if pkey not in live_unit_by_plat:
                    live_unit_by_plat[pkey] = (
                        float(obs.selling_price),
                        str(obs.product_name or (matched_seed["title"] if matched_seed else item["name"])),
                    )

            for plat_name, bucket in store_buckets.items():
                if any(x["name"] == item["name"] for x in bucket["items"]):
                    continue
                pkey = plat_name.lower()
                if pkey in live_unit_by_plat:
                    selling, matched_title = live_unit_by_plat[pkey]
                    is_live = True
                elif matched_seed and plat_name in matched_seed["rates"]:
                    base_rate = matched_seed["rates"][plat_name]
                    _, selling = apply_catalog_price_accurate(
                        base_rate,
                        cfg,
                        bucket["store"].store_markup,
                        explicit_mrp=float(matched_seed.get("mrp") or 0),
                    )
                    matched_title = matched_seed["title"]
                    is_live = False
                else:
                    continue
                matched_any = True
                line_total = round(selling * item["qty"], 2)
                bucket["items"].append({
                    "name": item["name"],
                    "matched_title": matched_title,
                    "qty": item["qty"],
                    "unit_price": selling,
                    "line_total": line_total,
                    "available": True,
                    "is_live_price": is_live,
                })
                bucket["total_price"] = round(bucket["total_price"] + line_total, 2)
                bucket["matched_count"] += 1

            if not matched_any:
                unmatched.append(item["name"])

        primary_term = cleaned_items[0]["name"]
        ranked = []
        for bucket in store_buckets.values():
            if bucket["matched_count"] <= 0:
                continue
            s = bucket["store"]
            direct_url = build_store_search_url(s, primary_term, clean_pin)
            aff_url = wrap_cuelinks_affiliate_url(direct_url, cfg)
            items_subtotal = round(bucket["total_price"], 2)
            delivery_fee = 0.0
            grand_total = round(items_subtotal + delivery_fee, 2)
            ranked.append({
                "platform": s.name,
                "category": s.category,
                "brand_color": s.brand_color,
                "delivery_time": s.eta_label,
                "matched_count": bucket["matched_count"],
                "total_items": len(cleaned_items),
                "total_requested": len(cleaned_items),
                "total_price": grand_total,
                "items_subtotal": items_subtotal,
                "delivery_fee": delivery_fee,
                "grand_total": grand_total,
                "savings_vs_highest": 0.0,
                "extra_vs_cheapest": 0.0,
                "is_cheapest": False,
                "affiliate_url": aff_url,
                "checkout_url": aff_url,
                "items": bucket["items"],
            })

        ranked.sort(key=lambda x: (-x["matched_count"], x["total_price"]))
        max_savings = 0.0
        if ranked:
            top_matched = ranked[0]["matched_count"]
            comparable = [r for r in ranked if r["matched_count"] == top_matched]
            highest = max(r["total_price"] for r in comparable)
            lowest = ranked[0]["total_price"]
            max_savings = round(max(0.0, highest - lowest), 2)
            ranked[0]["is_cheapest"] = True
            for r in comparable:
                r["savings_vs_highest"] = round(max(0.0, highest - r["total_price"]), 2)
                r["extra_vs_cheapest"] = round(max(0.0, r["total_price"] - lowest), 2)

        return {
            "pincode": clean_pin,
            "items_requested": len(cleaned_items),
            "cheapest_store": ranked[0] if ranked else None,
            "best_store": ranked[0] if ranked else None,
            "max_savings": max_savings,
            "stores": ranked,
            "unmatched_items": unmatched,
            "active_coupons": get_active_coupons_list(db, [r["platform"] for r in ranked]),
        }
    finally:
        db.close()


@app.post("/api/scan-list")
async def scan_grocery_list_or_cart(request: Request):
    body = await request.json()
    raw_b64 = str(body.get("image_base64") or "").strip()
    raw_mime = str(body.get("mime_type") or "image/jpeg").strip().lower()
    if not raw_b64:
        raise HTTPException(status_code=400, detail="Please upload or capture an image of a grocery list or cart screenshot.")
    mime_type = raw_mime if raw_mime in ("image/jpeg", "image/png", "image/webp") else "image/jpeg"
    cleaned_b64 = re.sub(r"^data:image/[a-zA-Z0-9.+-]+;base64,", "", raw_b64)
    if len(cleaned_b64) > 10_000_000:
        raise HTTPException(status_code=400, detail="Image is too large (max 7 MB).")

    gemini_key = os.getenv("GEMINI_API_KEY", "").strip()
    if not gemini_key:
        raise HTTPException(status_code=503, detail="Gemini AI Vision is not configured on the server (GEMINI_API_KEY missing).")

    payload = {
        "contents": [
            {
                "parts": [
                    {"inline_data": {"mime_type": mime_type, "data": cleaned_b64}},
                    {
                        "text": (
                            'Extract every grocery, household, electronics, or restaurant food item visible in this handwritten list, receipt, or shopping cart screenshot (English, Hindi, or Hinglish). '
                            'Respond strictly as JSON: {"source_hint":"handwritten_list","items":[{"name":"Aashirvaad Atta 5kg","qty":1,"category":"grocery"}]}. '
                            'Ignore totals, taxes, delivery fees, and store headers.'
                        )
                    },
                ]
            }
        ],
        "generationConfig": {"responseMimeType": "application/json"},
    }

    vision_model = os.getenv("GEMINI_VISION_MODEL", "gemini-2.0-flash").strip() or "gemini-2.0-flash"
    try:
        async with httpx.AsyncClient(timeout=20.0) as client:
            resp = await client.post(
                f"https://generativelanguage.googleapis.com/v1beta/models/{vision_model}:generateContent",
                headers={"x-goog-api-key": gemini_key, "Content-Type": "application/json"},
                json=payload,
            )
            if resp.status_code >= 400:
                raise HTTPException(status_code=502, detail=f"Gemini Vision API returned HTTP {resp.status_code}.")
            data = resp.json()
            raw_text = (
                data.get("candidates", [{}])[0]
                .get("content", {})
                .get("parts", [{}])[0]
                .get("text", "{}")
            )
            parsed = json.loads(raw_text)
            raw_items = parsed.get("items") if isinstance(parsed, dict) else []
            items = []
            for it in (raw_items or [])[:25]:
                if not isinstance(it, dict):
                    continue
                name = str(it.get("name") or "").strip()[:120]
                if len(name) < 2:
                    continue
                try:
                    qty = max(1, min(20, int(it.get("qty") or 1)))
                except Exception:
                    qty = 1
                cat = str(it.get("category") or "grocery").lower()
                if cat not in ("grocery", "food", "electronics", "fashion"):
                    cat = "grocery"
                items.append({"name": name, "qty": qty, "category": cat})
            if not items:
                raise HTTPException(status_code=422, detail="Could not read any grocery or food items from this photo.")
            return {"source_hint": str(parsed.get("source_hint") or "image_scan")[:60], "items": items}
    except HTTPException:
        raise
    except Exception as exc:
        raise HTTPException(status_code=502, detail=f"AI Scanner failed: {exc}")


INDIAN_BARCODE_CATALOG: dict[str, dict[str, str]] = {
    "8901725111113": {"product_name": "Aashirvaad Shudh Chakki Atta 5kg", "brand": "Aashirvaad", "category": "grocery"},
    "8901262010016": {"product_name": "Amul Taaza Toned Milk 1L", "brand": "Amul", "category": "grocery"},
    "8901262010023": {"product_name": "Amul Pasteurised Butter 100g", "brand": "Amul", "category": "grocery"},
    "8901058851441": {"product_name": "Maggi 2-Minute Masala Noodles 280g", "brand": "Maggi", "category": "grocery"},
    "8901030865046": {"product_name": "Tata Salt Vacuum Evaporated 1kg", "brand": "Tata", "category": "grocery"},
    "8906007280015": {"product_name": "Fortune Sunlite Refined Sunflower Oil 1L", "brand": "Fortune", "category": "grocery"},
    "8901491101837": {"product_name": "Lay's India's Magic Masala Chips 50g", "brand": "Lay's", "category": "grocery"},
    "8901764012273": {"product_name": "Coca-Cola Soft Drink 750ml", "brand": "Coca-Cola", "category": "grocery"},
}


@app.get("/api/barcode/{code}")
async def lookup_barcode(code: str):
    clean = re.sub(r"\D", "", code or "")
    if len(clean) < 8 or len(clean) > 14:
        raise HTTPException(status_code=400, detail="Invalid barcode format.")
    if clean in INDIAN_BARCODE_CATALOG:
        return {"barcode": clean, "found": True, **INDIAN_BARCODE_CATALOG[clean]}
    try:
        async with httpx.AsyncClient(timeout=4.5) as client:
            resp = await client.get(
                f"https://world.openfoodfacts.org/api/v2/product/{quote(clean)}.json",
                headers={"User-Agent": "JhatpatCompare/2.0"},
            )
            if resp.status_code == 200:
                payload = resp.json()
                prod = payload.get("product") or {}
                if payload.get("status") == 1 and prod.get("product_name"):
                    brand = (prod.get("brands") or "").split(",")[0].strip()
                    qty = (prod.get("quantity") or "").strip()
                    full = " ".join(x for x in [brand, str(prod.get("product_name")).strip(), qty] if x)[:120]
                    return {"barcode": clean, "found": True, "product_name": full, "brand": brand or "Verified", "category": "grocery"}
    except Exception:
        pass
    return {"barcode": clean, "found": False, "product_name": "", "brand": "", "category": "all"}


@app.get("/api/location/reverse")
async def reverse_geocode_location(lat: float, lng: float):
    if lat < -90 or lat > 90 or lng < -180 or lng > 180:
        raise HTTPException(status_code=400, detail="Invalid coordinates.")
    try:
        async with httpx.AsyncClient(timeout=4.5) as client:
            resp = await client.get(
                f"https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat={lat:.6f}&lon={lng:.6f}&zoom=16&addressdetails=1",
                headers={"User-Agent": "JhatpatCompare/2.0"},
            )
            if resp.status_code == 200:
                addr = (resp.json().get("address") or {})
                raw_pin = re.sub(r"\D", "", str(addr.get("postcode") or ""))
                pincode = raw_pin if PINCODE_PATTERN.match(raw_pin) else "482001"
                city = addr.get("city") or addr.get("town") or addr.get("village") or addr.get("state_district") or "India"
                area = addr.get("suburb") or addr.get("neighbourhood") or ""
                return {"pincode": pincode, "city": city, "area": area, "lat": lat, "lng": lng, "source": "gps"}
    except Exception:
        pass
    return {"pincode": "482001", "city": "Jabalpur", "area": "", "lat": lat, "lng": lng, "source": "gps"}


@app.get("/api/notifications")
def list_deal_notifications(limit: int = 30):
    safe_limit = max(1, min(50, limit))
    db = SessionLocal()
    try:
        rows = (
            db.query(DealNotification)
            .filter(DealNotification.title != "⚡ Flash Deal: Aashirvaad Atta 5kg")
            .order_by(DealNotification.id.desc())
            .limit(safe_limit)
            .all()
        )
        return {
            "notifications": [
                {
                    "id": n.id,
                    "title": n.title,
                    "message": n.message,
                    "deep_link_query": n.deep_link_query,
                    "deep_link_url": n.deep_link_url,
                    "category": n.category,
                    "created_at": n.created_at.isoformat() if n.created_at else "",
                }
                for n in rows
            ]
        }
    finally:
        db.close()


@app.post("/api/notifications/register-token")
async def register_push_token(request: Request):
    body = await request.json()
    device_id = str(body.get("device_id") or "").strip()
    fcm_token = str(body.get("fcm_token") or "").strip()
    platform = str(body.get("platform") or "android").strip()[:20]
    if not DEVICE_ID_PATTERN.match(device_id) or len(fcm_token) < 20 or len(fcm_token) > 512:
        raise HTTPException(status_code=400, detail="Valid device_id and fcm_token are required.")
    db = SessionLocal()
    try:
        row = db.query(DevicePushToken).filter(DevicePushToken.device_id == device_id).first()
        if row:
            row.fcm_token = fcm_token
            row.platform = platform
            row.updated_at = datetime.utcnow()
        else:
            db.add(DevicePushToken(device_id=device_id, fcm_token=fcm_token, platform=platform))
        db.commit()
        return {"status": "registered"}
    finally:
        db.close()


async def _bg_refresh_swr_coupons(swr_key: str, platform: str) -> None:
    if swr_key in _SWR_REFRESHING_KEYS:
        return
    _SWR_REFRESHING_KEYS.add(swr_key)
    try:
        db = SessionLocal()
        try:
            db.expire_all()
            cfg = db.query(AppConfig).order_by(AppConfig.id.asc()).first() or AppConfig()
            await fetch_cuelinks_live_offers(cfg, force_refresh=True)
            plat_list = [platform] if platform.strip() else None
            fresh = {
                "coupons": get_active_coupons_list(db, plat_list),
                "cuelinks_configured": bool(os.getenv("CUELINKS_API_KEY", "").strip() or (cfg.cuelinks_api_key_db or "").strip()),
                "cuelinks_pub_id_active": bool(_resolve_cuelinks_pub_id(cfg)),
            }
            _swr_cache_set(swr_key, fresh)
        finally:
            db.close()
    except Exception:
        pass
    finally:
        _SWR_REFRESHING_KEYS.discard(swr_key)


@app.get("/api/coupons")
async def list_active_coupons(platform: str = "", refresh: bool = False):
    swr_key = f"coupons::{platform.strip().lower()}"
    db = SessionLocal()
    try:
        db.expire_all()
        cfg = db.query(AppConfig).order_by(AppConfig.id.asc()).first() or AppConfig()
        if not refresh:
            cached_payload, is_stale = _swr_cache_get(swr_key, fresh_ttl=900.0, stale_ttl=7200.0)
            if cached_payload is not None:
                if is_stale:
                    asyncio.create_task(_bg_refresh_swr_coupons(swr_key, platform))
                return _reapply_cuelinks_wrapping_on_cached_deals(cached_payload, cfg)

        await fetch_cuelinks_live_offers(cfg, force_refresh=refresh)
        plat_list = [platform] if platform.strip() else None
        payload = {
            "coupons": get_active_coupons_list(db, plat_list),
            "cuelinks_configured": bool(os.getenv("CUELINKS_API_KEY", "").strip() or (cfg.cuelinks_api_key_db or "").strip()),
            "cuelinks_pub_id_active": bool(_resolve_cuelinks_pub_id(cfg)),
        }
        _swr_cache_set(swr_key, payload)
        return payload
    finally:
        db.close()


DAILY_SCRATCH_REWARDS = [
    {"reward_type": "coins", "reward_value": 3.0, "reward_title": "₹3 Bonus Wallet Coins Credited!", "coupon_code": ""},
    {"reward_type": "coins", "reward_value": 5.0, "reward_title": "₹5 Bonus Wallet Coins Credited!", "coupon_code": ""},
    {"reward_type": "coins", "reward_value": 2.0, "reward_title": "₹2 Daily Login Bonus Credited!", "coupon_code": ""},
    {"reward_type": "coins", "reward_value": 7.0, "reward_title": "₹7 Mega Check-In Bonus Credited!", "coupon_code": ""},
    {"reward_type": "coins", "reward_value": 10.0, "reward_title": "₹10 Golden Scratch Jackpot Credited!", "coupon_code": ""},
    {"reward_type": "coins", "reward_value": 4.0, "reward_title": "₹4 Instant Cashback Bonus Credited!", "coupon_code": ""},
]


@app.get("/api/scratch-card/status")
def scratch_card_status(request: Request, device_id: str = ""):
    claim_date = get_today_ist_date_str()
    clean_dev = device_id.strip()
    db = SessionLocal()
    try:
        authed = resolve_authenticated_user_py(request, db)
        effective_dev = authed.device_id if authed else clean_dev
        if not DEVICE_ID_PATTERN.match(effective_dev) or (not authed and effective_dev.startswith("MOB_")):
            return {"claimed_today": False, "claim_date": claim_date, "today_reward": None}
        row = db.query(ScratchClaim).filter(ScratchClaim.device_id == effective_dev, ScratchClaim.claim_date == claim_date).first()
        today_reward = None
        if row:
            r_val = float(row.reward_value or 3.0)
            is_legacy_coupon = bool((row.coupon_code or "").strip()) or row.reward_type == "coupon"
            today_reward = {
                "reward_type": "coins",
                "reward_value": 5.0 if is_legacy_coupon else r_val,
                "reward_title": "₹5 Daily Wallet Bonus Credited!" if is_legacy_coupon else row.reward_title,
                "coupon_code": "",
            }
        return {
            "claimed_today": bool(row),
            "claim_date": claim_date,
            "today_reward": today_reward,
        }
    finally:
        db.close()


@app.post("/api/scratch-card/claim")
async def claim_scratch_card(request: Request):
    body = await request.json()
    clean_dev = str(body.get("device_id") or "").strip()
    claim_date = get_today_ist_date_str()
    db = SessionLocal()
    try:
        authed = resolve_authenticated_user_py(request, db)
        effective_dev = authed.device_id if authed else clean_dev
        if not DEVICE_ID_PATTERN.match(effective_dev):
            raise HTTPException(status_code=400, detail="Valid device_id is required.")
        if not authed and effective_dev.startswith("MOB_"):
            raise HTTPException(status_code=401, detail="Please sign in to access your cloud wallet.")
        existing = db.query(ScratchClaim).filter(ScratchClaim.device_id == effective_dev, ScratchClaim.claim_date == claim_date).first()
        if existing:
            r_val = float(existing.reward_value or 3.0)
            is_legacy_coupon = bool((existing.coupon_code or "").strip()) or existing.reward_type == "coupon"
            return {
                "already_claimed": True,
                "claim_date": claim_date,
                "reward": {
                    "reward_type": "coins",
                    "reward_value": 5.0 if is_legacy_coupon else r_val,
                    "reward_title": "₹5 Daily Wallet Bonus Credited!" if is_legacy_coupon else existing.reward_title,
                    "coupon_code": "",
                },
            }
        user = authed or db.query(UserWallet).filter(UserWallet.device_id == effective_dev).first()
        if not user:
            my_code = "JHP" + effective_dev[-5:].upper()
            if db.query(UserWallet).filter(UserWallet.referral_code == my_code).first():
                my_code = "JHP" + secrets.token_hex(3).upper()
            user = UserWallet(device_id=effective_dev, referral_code=my_code)
            db.add(user)
            db.flush()

        chosen = DAILY_SCRATCH_REWARDS[secrets.randbelow(len(DAILY_SCRATCH_REWARDS))]
        db.add(
            ScratchClaim(
                device_id=effective_dev,
                claim_date=claim_date,
                reward_type=chosen["reward_type"],
                reward_value=chosen["reward_value"],
                reward_title=chosen["reward_title"],
                coupon_code=chosen["coupon_code"],
            )
        )
        if chosen["reward_type"] == "coins" and chosen["reward_value"] > 0:
            user.balance = round((user.balance or 0.0) + chosen["reward_value"], 2)
        db.commit()
        return {"already_claimed": False, "claim_date": claim_date, "reward": chosen}
    finally:
        db.close()


@app.post("/api/wallet/track-saving")
async def track_user_saving(request: Request):
    body = await request.json()
    clean_dev = str(body.get("device_id") or "").strip()
    platform = str(body.get("platform") or body.get("clicked_store") or body.get("store") or "").strip()[:48]
    query_txt = str(body.get("query") or "").strip()[:160]
    product_txt = str(body.get("product_name") or "").strip()[:200]
    pincode_txt = str(body.get("pincode") or "").strip()[:12]
    target_url = str(body.get("url") or body.get("affiliate_url") or "").strip()[:500]
    try:
        raw_val = body.get("saved_amount") if body.get("saved_amount") is not None else body.get("saving_amount")
        saved = max(0.0, min(25000.0, round(float(raw_val or 0), 2)))
    except Exception:
        saved = 0.0
    db = SessionLocal()
    try:
        authed = resolve_authenticated_user_py(request, db)
        effective_dev = authed.device_id if authed else clean_dev
        if not DEVICE_ID_PATTERN.match(effective_dev):
            raise HTTPException(status_code=400, detail="Valid device_id is required.")
        if not authed and effective_dev.startswith("MOB_"):
            raise HTTPException(status_code=401, detail="Please sign in to access your cloud wallet.")
        user = authed or db.query(UserWallet).filter(UserWallet.device_id == effective_dev).first()
        if not user:
            my_code = "JHP" + effective_dev[-5:].upper()
            if db.query(UserWallet).filter(UserWallet.referral_code == my_code).first():
                my_code = "JHP" + secrets.token_hex(3).upper()
            user = UserWallet(device_id=effective_dev, referral_code=my_code)
            db.add(user)
            db.flush()
        user.total_money_saved = round((user.total_money_saved or 0.0) + saved, 2)
        user.deals_clicked_count = (user.deals_clicked_count or 0) + 1
        user.last_active_at = datetime.utcnow()
        if platform and not user.preferred_store:
            user.preferred_store = platform[:40]
        db.commit()
        record_user_activity_log_py(
            db,
            user=user,
            device_id=effective_dev,
            event_type="click",
            query=query_txt or product_txt or platform,
            matched_product=product_txt,
            pincode=pincode_txt,
            clicked_store=platform,
            saved_amount=saved,
            target_url=target_url,
        )
        return {
            "total_money_saved": user.total_money_saved,
            "deals_clicked_count": user.deals_clicked_count,
        }
    finally:
        db.close()


@app.post("/api/track-click")
async def track_store_click_py(request: Request):
    try:
        body = await request.json()
    except Exception:
        body = {}
    if not isinstance(body, dict):
        body = {}
    clean_dev = str(body.get("device_id") or "").strip()
    store_name = str(body.get("clicked_store") or body.get("platform") or body.get("store") or "").strip()[:48]
    query_txt = str(body.get("query") or "").strip()[:160]
    product_txt = str(body.get("product_name") or "").strip()[:200]
    pincode_txt = str(body.get("pincode") or "").strip()[:12]
    target_url = str(body.get("url") or body.get("affiliate_url") or "").strip()[:500]
    try:
        saved = max(0.0, min(25000.0, round(float(body.get("saved_amount") or 0), 2)))
    except Exception:
        saved = 0.0
    db = SessionLocal()
    try:
        authed = resolve_authenticated_user_py(request, db)
        user = authed or (
            db.query(UserWallet).filter(UserWallet.device_id == clean_dev).first()
            if DEVICE_ID_PATTERN.match(clean_dev)
            else None
        )
        if user:
            user.deals_clicked_count = (user.deals_clicked_count or 0) + 1
            user.last_active_at = datetime.utcnow()
            db.commit()
        record_user_activity_log_py(
            db,
            user=user,
            device_id=user.device_id if user else clean_dev,
            event_type="click",
            query=query_txt or product_txt or store_name,
            matched_product=product_txt,
            pincode=pincode_txt,
            clicked_store=store_name,
            saved_amount=saved,
            target_url=target_url,
        )
        return {"status": "ok"}
    finally:
        db.close()


def _serialize_cms_item(item: AdminCmsItem) -> dict[str, Any]:
    return {
        "id": item.id,
        "section_type": item.section_type or "banner",
        "title": item.title or "",
        "subtitle": item.subtitle or "",
        "badge_text": item.badge_text or "",
        "image_url": item.image_url or "",
        "action_query": item.action_query or "",
        "action_url": item.action_url or "",
        "store_name": item.store_name or "",
        "offer_price": item.offer_price or 0.0,
        "mrp": item.mrp or 0.0,
        "sort_order": item.sort_order or 0,
        "is_active": bool(item.is_active),
        "created_at": item.created_at.isoformat() if item.created_at else "",
    }


@app.get("/api/cms")
def public_cms_feed():
    db = SessionLocal()
    try:
        items = (
            db.query(AdminCmsItem)
            .filter(AdminCmsItem.is_active == True)
            .order_by(AdminCmsItem.sort_order.asc(), AdminCmsItem.id.desc())
            .all()
        )
        serialized = [_serialize_cms_item(i) for i in items]
        return {
            "banners": [i for i in serialized if i["section_type"] == "banner"],
            "deals": [i for i in serialized if i["section_type"] == "deal"],
            "trending": [i for i in serialized if i["section_type"] == "trending"],
            "items": serialized,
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

        db.add(
            VoucherOrder(
                order_id=str(order_data["id"]),
                voucher_id=v.id,
                amount_paise=amount_paise,
                status="created",
            )
        )
        db.commit()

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
            v_order = (
                db.query(VoucherOrder)
                .filter(
                    VoucherOrder.order_id == razorpay_order_id.strip(),
                    VoucherOrder.voucher_id == voucher_id,
                    VoucherOrder.status == "created",
                )
                .first()
            )
            if not v_order:
                raise HTTPException(status_code=400, detail="Razorpay order does not match this voucher or was already used.")
            v_order.status = "paid"
            v_order.payment_id = razorpay_payment_id.strip()[:80]

        v = db.query(Voucher).filter(Voucher.id == voucher_id, Voucher.is_sold == False).first()
        if not v:
            raise HTTPException(status_code=404, detail="Voucher already claimed or out of stock.")

        claimed = db.execute(
            text("UPDATE vouchers SET is_sold = :sold WHERE id = :vid AND is_sold = :avail"),
            {"sold": True, "vid": voucher_id, "avail": False},
        )
        if not claimed.rowcount:
            raise HTTPException(status_code=409, detail="Voucher already claimed.")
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
def register_wallet(request: Request, device_id: str = Form(...), apply_ref_code: Optional[str] = Form(None)):
    clean_device = device_id.strip()
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        authed = resolve_authenticated_user_py(request, db)
        effective_device = authed.device_id if authed else clean_device
        if not DEVICE_ID_PATTERN.match(effective_device):
            raise HTTPException(status_code=400, detail="Invalid device_id.")
        if not authed and effective_device.startswith("MOB_"):
            raise HTTPException(status_code=401, detail="Please sign in to access your cloud wallet.")
        user = authed or db.query(UserWallet).filter(UserWallet.device_id == effective_device).first()
        referral_message = None
        referral_error = None

        if not user:
            my_code = "JHP" + effective_device[-5:].upper()
            if db.query(UserWallet).filter(UserWallet.referral_code == my_code).first():
                my_code = "JHP" + secrets.token_hex(3).upper()
            user = UserWallet(device_id=effective_device, referral_code=my_code)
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
            .filter(WithdrawalRequest.device_id == user.device_id)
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
            "total_money_saved": user.total_money_saved or 0.0,
            "deals_clicked_count": user.deals_clicked_count or 0,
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
def credit_ad_share_reward(request: Request, device_id: str = Form(...)):
    clean_device = device_id.strip()
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        authed = resolve_authenticated_user_py(request, db)
        effective_device = authed.device_id if authed else clean_device
        if not DEVICE_ID_PATTERN.match(effective_device):
            raise HTTPException(status_code=400, detail="Invalid device_id.")
        if not authed and effective_device.startswith("MOB_"):
            raise HTTPException(status_code=401, detail="Please sign in to access your cloud wallet.")
        user = authed or db.query(UserWallet).filter(UserWallet.device_id == effective_device).first()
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
def request_withdrawal(request: Request, device_id: str = Form(...), upi_id: str = Form(...)):
    clean_device = device_id.strip()
    clean_upi = upi_id.strip()
    if not UPI_PATTERN.match(clean_upi):
        raise HTTPException(status_code=400, detail="Please enter a valid UPI ID (e.g. yourname@okaxis).")

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        authed = resolve_authenticated_user_py(request, db)
        effective_device = authed.device_id if authed else clean_device
        if not DEVICE_ID_PATTERN.match(effective_device):
            raise HTTPException(status_code=400, detail="Invalid device_id.")
        if not authed and effective_device.startswith("MOB_"):
            raise HTTPException(status_code=401, detail="Please sign in to access your cloud wallet.")
        user = authed or db.query(UserWallet).filter(UserWallet.device_id == effective_device).first()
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
        db.add(WithdrawalRequest(device_id=user.device_id, upi_id=clean_upi, amount=payout, status="Pending"))
        db.commit()
        return {
            "status": "success",
            "amount": payout,
            "message": f"UPI withdrawal request for ₹{payout:.2f} submitted for Admin approval.",
        }
    finally:
        db.close()


ADMIN_LOGIN_PAGE_HTML = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>JhatpatCompare — Master Admin Login</title>
  <style>
    * { box-sizing: border-box; }
    body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; background: linear-gradient(135deg, #0A1E3D 0%, #102D5A 100%); min-height: 100vh; display: flex; align-items: center; justify-content: center; padding: 20px; color: #0F172A; }
    .login-card { width: 100%; max-width: 420px; background: #fff; border-radius: 18px; padding: 28px; box-shadow: 0 24px 48px rgba(0,0,0,0.28); }
    .brand { display: flex; align-items: center; gap: 10px; margin-bottom: 8px; }
    .pill { background: #F7C948; color: #0A1E3D; font-size: 11px; font-weight: 800; padding: 3px 8px; border-radius: 6px; }
    h1 { margin: 0; font-size: 21px; color: #0A1E3D; }
    .sub { font-size: 13px; color: #64748B; margin-bottom: 20px; }
    label { display: block; font-size: 12px; font-weight: 700; color: #334155; margin-bottom: 5px; }
    input { width: 100%; padding: 11px 12px; border: 1px solid #CBD5E1; border-radius: 10px; font-size: 14px; background: #F8FAFC; margin-bottom: 14px; }
    input:focus { outline: none; border-color: #059669; background: #fff; }
    .err { display: none; background: #FEF2F2; color: #B91C1C; border: 1px solid #FECACA; padding: 10px 12px; border-radius: 10px; font-size: 13px; font-weight: 600; margin-bottom: 14px; }
    button { width: 100%; background: #059669; color: #fff; border: none; padding: 12px 16px; border-radius: 10px; font-weight: 700; font-size: 14px; cursor: pointer; }
    button:hover { background: #047857; }
    button:disabled { opacity: 0.65; cursor: not-allowed; }
  </style>
</head>
<body>
  <div class="login-card">
    <div class="brand">
      <h1>JhatpatCompare Admin</h1>
      <span class="pill">MASTER</span>
    </div>
    <div class="sub">Sign in with your Admin username or email to access Analytics, Affiliates, CMS &amp; Client Inspector.</div>
    <div id="login-err" class="err"></div>
    <form id="admin-login-form" onsubmit="return submitAdminLogin(event)">
      <label>Admin Username or Email</label>
      <input type="text" id="adm_user" value="admin" autocomplete="username" required />
      <label>Admin Password</label>
      <input type="password" id="adm_pass" placeholder="Enter admin password" autocomplete="current-password" required />
      <button type="submit" id="adm_btn">Sign In to Master Admin</button>
    </form>
  </div>
  <script>
    function showLoginErr(msg) {
      const el = document.getElementById('login-err');
      el.textContent = msg || 'Login failed.';
      el.style.display = 'block';
    }
    async function submitAdminLogin(e) {
      e.preventDefault();
      const btn = document.getElementById('adm_btn');
      const err = document.getElementById('login-err');
      err.style.display = 'none';
      const username = (document.getElementById('adm_user').value || '').trim().toLowerCase() || 'admin';
      const password = document.getElementById('adm_pass').value || '';
      if (!password.trim()) { showLoginErr('Please enter your admin password.'); return false; }
      btn.disabled = true;
      btn.textContent = 'Signing in...';
      try {
        const resp = await fetch('/api/admin/login', {
          method: 'POST',
          credentials: 'same-origin',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ username: username, password: password })
        });
        const data = await resp.json().catch(function() { return {}; });
        if (!resp.ok) {
          showLoginErr(data.detail || ('Login failed (HTTP ' + resp.status + ').'));
          return false;
        }
        if (data.token) {
          try { localStorage.setItem('jhatpat_admin_token', data.token); } catch (_) {}
          try { localStorage.setItem('jhatpat_admin_user', username); } catch (_) {}
        }
        window.location.href = '/admin';
      } catch (ex) {
        showLoginErr('Could not connect to server: ' + ex.message);
      } finally {
        btn.disabled = false;
        btn.textContent = 'Sign In to Master Admin';
      }
      return false;
    }
  </script>
</body>
</html>"""

ADMIN_DASHBOARD_EXTRA_JS = """
<script>
function badgeForStatus(status, customLabel) {
  if (status === 'working') {
    return '<span style="display:inline-block;padding:3px 9px;border-radius:999px;font-size:11px;font-weight:700;background:#dcfce7;color:#166534;">&#128994; ' + (customLabel || 'Working') + '</span>';
  }
  if (status === 'warning') {
    return '<span style="display:inline-block;padding:3px 9px;border-radius:999px;font-size:11px;font-weight:700;background:#fef9c3;color:#854d0e;">&#128993; ' + (customLabel || 'Not Configured') + '</span>';
  }
  return '<span style="display:inline-block;padding:3px 9px;border-radius:999px;font-size:11px;font-weight:700;background:#fee2e2;color:#991b1b;">&#128308; ' + (customLabel || 'Failed') + '</span>';
}

function escapeHtml(str) {
  return String(str || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function adminAuthHeaders(extra) {
  const h = Object.assign({}, extra || {});
  try {
    const tok = localStorage.getItem('jhatpat_admin_token');
    if (tok && !h['Authorization']) h['Authorization'] = 'Bearer ' + tok;
  } catch (_) {}
  return h;
}

function switchAdminTab(tabName) {
  const panels = document.querySelectorAll('.admin-tab-panel');
  const btns = document.querySelectorAll('.admin-tab-btn');
  if (tabName === 'all') {
    panels.forEach(function(p) { p.style.display = 'block'; });
  } else {
    panels.forEach(function(p) {
      p.style.display = (p.getAttribute('data-tab') === tabName) ? 'block' : 'none';
    });
  }
  btns.forEach(function(b) {
    if (b.getAttribute('data-tab') === tabName) {
      b.style.background = '#059669';
      b.style.color = '#ffffff';
      b.style.borderColor = '#059669';
    } else {
      b.style.background = '#ffffff';
      b.style.color = '#334155';
      b.style.borderColor = '#cbd5e1';
    }
  });
  try { localStorage.setItem('jhatpat_admin_active_tab', tabName); } catch (_) {}
}

let _OVERVIEW_CACHE = null;

async function loadAdminOverviewData() {
  try {
    const resp = await fetch('/api/admin/overview', {
      credentials: 'same-origin',
      headers: adminAuthHeaders()
    });
    if (resp.status === 401) {
      try { localStorage.removeItem('jhatpat_admin_token'); } catch (_) {}
      return;
    }
    if (!resp.ok) return;
    const data = await resp.json();
    _OVERVIEW_CACHE = data;
    renderAnalyticsOverview(data.analytics || {});
    renderLeadsTable(data.leads || []);
    renderCmsTable(data.cms_items || []);
  } catch (err) {
    console.error('Overview load failed:', err);
  }
}

function renderAnalyticsOverview(a) {
  const setTxt = function(id, val) {
    const el = document.getElementById(id);
    if (el) el.textContent = String(val);
  };
  setTxt('kpi-reg-users', a.total_registered_users || 0);
  setTxt('kpi-guest-users', (a.total_guest_users || 0) + ' Guest Devices');
  setTxt('kpi-daily-searches', a.daily_active_searches || 0);
  setTxt('kpi-total-searches', (a.total_searches_all_time || 0) + ' Total Searches');
  setTxt('kpi-aff-clicks', a.total_affiliate_clicks || 0);
  setTxt('kpi-active-alerts', a.active_price_drop_alerts || 0);
  const topEl = document.getElementById('kpi-top-products');
  if (topEl) {
    const items = a.most_compared_products || [];
    if (!items.length) {
      topEl.innerHTML = '<div class="empty" style="padding:10px;">No search logs recorded yet.</div>';
    } else {
      topEl.innerHTML = '<table><thead><tr><th>Product / Query</th><th>Searches</th></tr></thead><tbody>'
        + items.map(function(it) {
            return '<tr><td><strong>' + escapeHtml(it.query) + '</strong></td><td class="mono">' + escapeHtml(it.count) + '</td></tr>';
          }).join('')
        + '</tbody></table>';
    }
  }
}

function renderLeadsTable(leads) {
  const tbody = document.getElementById('leads-tbody');
  if (!tbody) return;
  const q = ((document.getElementById('leads-search-input') || {}).value || '').trim().toLowerCase();
  const filtered = (leads || []).filter(function(u) {
    if (!q) return true;
    const hay = [u.full_name, u.mobile_number, u.google_email, u.device_id, u.referral_code, u.preferred_store].join(' ').toLowerCase();
    return hay.indexOf(q) !== -1;
  });
  if (!filtered.length) {
    tbody.innerHTML = '<tr><td colspan="8" class="empty">No matching users found.</td></tr>';
    return;
  }
  tbody.innerHTML = filtered.map(function(u) {
    const blockedBadge = u.is_blocked
      ? '<span style="background:#fee2e2;color:#991b1b;padding:2px 7px;border-radius:999px;font-size:10.5px;font-weight:700;">BLOCKED</span>'
      : '<span style="background:#dcfce7;color:#166534;padding:2px 7px;border-radius:999px;font-size:10.5px;font-weight:700;">ACTIVE</span>';
    return '<tr style="cursor:pointer;" onclick="openClientInspector(' + u.id + ')">'
      + '<td><strong>' + escapeHtml(u.full_name || 'Guest') + '</strong><div class="sub">' + escapeHtml(u.account_type || 'Guest') + ' · ' + blockedBadge + '</div></td>'
      + '<td class="mono">' + escapeHtml(u.mobile_number || u.google_email || u.device_id) + '</td>'
      + '<td class="mono">₹' + Number(u.balance || 0).toFixed(0) + '</td>'
      + '<td class="mono" style="color:#059669;font-weight:700;">₹' + Number(u.total_money_saved || 0).toFixed(0) + '</td>'
      + '<td class="mono">' + (u.total_searches || 0) + ' / ' + (u.deals_clicked_count || 0) + '</td>'
      + '<td>' + escapeHtml(u.preferred_store || 'Auto') + '</td>'
      + '<td class="mono">' + escapeHtml((u.last_active_at || u.created_at || '').slice(0, 10)) + '</td>'
      + '<td><button type="button" class="btn-sm" onclick="event.stopPropagation();openClientInspector(' + u.id + ')">Inspect</button></td>'
      + '</tr>';
  }).join('');
}

async function openClientInspector(userId) {
  const modal = document.getElementById('client-inspector-modal');
  const body = document.getElementById('client-inspector-body');
  if (!modal || !body) return;
  modal.style.display = 'flex';
  body.innerHTML = '<div class="empty">Loading full Client Profile &amp; Activity History...</div>';
  try {
    const resp = await fetch('/api/admin/users/' + userId + '/details', {
      credentials: 'same-origin',
      headers: adminAuthHeaders()
    });
    const d = await resp.json();
    if (!resp.ok) throw new Error(d.detail || ('HTTP ' + resp.status));
    const p = d.profile || {};
    const w = d.wallet || {};
    const hist = d.activity_history || [];
    const alerts = d.price_alerts || [];
    const blockBtnLabel = p.is_blocked ? 'Unblock Account' : 'Block Account';
    const blockBtnClass = p.is_blocked ? 'btn-sm' : 'btn-sm btn-red';

    const histRows = hist.length
      ? hist.map(function(h) {
          const isClick = h.event_type === 'click';
          const badge = isClick
            ? '<span style="background:#dbeafe;color:#1e40af;padding:2px 6px;border-radius:6px;font-size:11px;font-weight:700;">CLICK</span>'
            : '<span style="background:#ecfdf5;color:#065f46;padding:2px 6px;border-radius:6px;font-size:11px;font-weight:700;">SEARCH</span>';
          return '<tr>'
            + '<td class="mono" style="font-size:11px;">' + escapeHtml((h.created_at || '').replace('T', ' ').slice(0, 16)) + '</td>'
            + '<td>' + badge + '</td>'
            + '<td><strong>' + escapeHtml(h.matched_product || h.query || '-') + '</strong>' + (h.query && h.matched_product && h.query !== h.matched_product ? '<div class="sub">Query: ' + escapeHtml(h.query) + '</div>' : '') + '</td>'
            + '<td>' + escapeHtml(h.clicked_store || '-') + '</td>'
            + '<td class="mono">' + escapeHtml(h.pincode || '-') + '</td>'
            + '<td class="mono">' + (h.saved_amount > 0 ? ('₹' + Number(h.saved_amount).toFixed(0)) : '-') + '</td>'
            + '</tr>';
        }).join('')
      : '<tr><td colspan="6" class="empty">No search or store click events recorded for this user yet.</td></tr>';

    const alertRows = alerts.length
      ? alerts.map(function(al) {
          return '<li><strong>' + escapeHtml(al.query) + '</strong> · Target: ₹' + Number(al.target_price || 0).toFixed(0) + ' · Last Best: ₹' + Number(al.last_best_price || 0).toFixed(0) + ' (' + escapeHtml(al.last_best_platform || '-') + ')</li>';
        }).join('')
      : '<li class="sub">No saved price alerts.</li>';

    body.innerHTML = ''
      + '<div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:10px;border-bottom:1px solid #e2e8f0;padding-bottom:12px;margin-bottom:14px;">'
      + '<div><h2 style="margin:0;">' + escapeHtml(p.full_name) + '</h2><div class="sub">ID #' + p.id + ' · ' + escapeHtml(p.account_type) + ' · Device: ' + escapeHtml(p.device_id) + '</div></div>'
      + '<div style="display:flex;gap:8px;flex-wrap:wrap;">'
      + '<button type="button" class="' + blockBtnClass + '" onclick="toggleBlockUser(' + p.id + ', ' + (!p.is_blocked) + ')">' + blockBtnLabel + '</button>'
      + '<button type="button" class="btn-sm" style="background:#0f172a;" onclick="promptResetUserPw(' + p.id + ')">Reset Password</button>'
      + '</div></div>'
      + '<div class="grid" style="margin-bottom:16px;">'
      + '<div style="background:#f8fafc;border:1px solid #e2e8f0;border-radius:10px;padding:12px;"><strong>Identity &amp; Contact</strong><div style="font-size:12.5px;margin-top:6px;line-height:1.6;">Mobile: <strong class="mono">' + escapeHtml(p.mobile_number || 'Not linked') + '</strong><br/>Email: <strong>' + escapeHtml(p.google_email || 'None') + '</strong><br/>Joined: <span class="mono">' + escapeHtml((p.created_at || '').slice(0, 16)) + '</span><br/>Last Active: <span class="mono">' + escapeHtml((p.last_active_at || '').slice(0, 16)) + '</span></div></div>'
      + '<div style="background:#f8fafc;border:1px solid #e2e8f0;border-radius:10px;padding:12px;"><strong>Wallet &amp; Savings</strong><div style="font-size:12.5px;margin-top:6px;line-height:1.6;">Wallet Balance: <strong>₹' + Number(w.balance || 0).toFixed(2) + '</strong><br/>Total Saved: <strong style="color:#059669;">₹' + Number(w.total_money_saved || 0).toFixed(2) + '</strong><br/>Preferred Store: <strong>' + escapeHtml(w.preferred_store || 'Auto') + '</strong><br/>Searches: <strong>' + (w.total_searches || 0) + '</strong> · Clicks: <strong>' + (w.deals_clicked_count || 0) + '</strong></div></div>'
      + '</div>'
      + '<div style="margin-bottom:14px;"><strong>Saved Price Drop Alerts (' + alerts.length + ')</strong><ul style="margin:6px 0 0 18px;font-size:12.5px;">' + alertRows + '</ul></div>'
      + '<div><strong>Complete Search &amp; Store Click History (' + hist.length + ')</strong>'
      + '<div style="max-height:300px;overflow:auto;border:1px solid #e2e8f0;border-radius:10px;margin-top:6px;">'
      + '<table style="margin-top:0;"><thead><tr><th>Time (UTC)</th><th>Type</th><th>Product / Query</th><th>Clicked Store</th><th>Pincode</th><th>Saved</th></tr></thead><tbody>' + histRows + '</tbody></table>'
      + '</div></div>';
  } catch (err) {
    body.innerHTML = '<div style="color:#dc2626;padding:16px;">Failed to load user inspector: ' + escapeHtml(err.message) + '</div>';
  }
}

function closeClientInspector() {
  const modal = document.getElementById('client-inspector-modal');
  if (modal) modal.style.display = 'none';
}

async function promptResetUserPw(userId) {
  const npw = window.prompt('Enter new temporary password (6-72 chars):');
  if (!npw || npw.trim().length < 6) {
    if (npw !== null) alert('Password must be at least 6 characters.');
    return;
  }
  const resp = await fetch('/api/admin/users/' + userId + '/reset-password', {
    method: 'POST',
    credentials: 'same-origin',
    headers: adminAuthHeaders({ 'Content-Type': 'application/json' }),
    body: JSON.stringify({ new_password: npw.trim() })
  });
  const d = await resp.json().catch(function() { return {}; });
  alert(d.message || d.detail || ('HTTP ' + resp.status));
  if (resp.ok) openClientInspector(userId);
}

async function toggleBlockUser(userId, targetBlocked) {
  const resp = await fetch('/api/admin/users/' + userId + '/block', {
    method: 'POST',
    credentials: 'same-origin',
    headers: adminAuthHeaders({ 'Content-Type': 'application/json' }),
    body: JSON.stringify({ is_blocked: !!targetBlocked })
  });
  const d = await resp.json().catch(function() { return {}; });
  if (!resp.ok) { alert(d.detail || 'Action failed'); return; }
  await loadAdminOverviewData();
  openClientInspector(userId);
}

function renderCmsTable(items) {
  const tbody = document.getElementById('cms-tbody');
  if (!tbody) return;
  if (!items || !items.length) {
    tbody.innerHTML = '<tr><td colspan="6" class="empty">No CMS banners, deals, or trending items yet. Add one above!</td></tr>';
    return;
  }
  tbody.innerHTML = items.map(function(it) {
    return '<tr>'
      + '<td><strong>' + escapeHtml((it.section_type || 'banner').toUpperCase()) + '</strong></td>'
      + '<td><strong>' + escapeHtml(it.title) + '</strong><div class="sub">' + escapeHtml(it.subtitle || '') + '</div></td>'
      + '<td>' + escapeHtml(it.store_name || '-') + ' · ' + escapeHtml(it.badge_text || '') + '</td>'
      + '<td class="mono">' + (it.offer_price > 0 ? ('₹' + Number(it.offer_price).toFixed(0)) : '-') + '</td>'
      + '<td><button type="button" class="btn-sm" onclick="toggleCmsActive(' + it.id + ', ' + (!it.is_active) + ')">' + (it.is_active ? 'ON (Active)' : 'OFF (Hidden)') + '</button></td>'
      + '<td><button type="button" class="btn-sm btn-red" onclick="deleteCmsItem(' + it.id + ')">Delete</button></td>'
      + '</tr>';
  }).join('');
}

async function createCmsItem(e) {
  e.preventDefault();
  const f = e.target;
  const st = document.getElementById('cms-status-msg');
  const payload = {
    section_type: f.section_type.value,
    title: f.title.value.trim(),
    subtitle: f.subtitle.value.trim(),
    badge_text: f.badge_text.value.trim(),
    store_name: f.store_name.value.trim(),
    offer_price: parseFloat(f.offer_price.value || '0') || 0,
    mrp: parseFloat(f.mrp.value || '0') || 0,
    image_url: f.image_url.value.trim(),
    action_query: f.action_query.value.trim(),
    action_url: f.action_url.value.trim(),
    sort_order: parseInt(f.sort_order.value || '0', 10) || 0,
    is_active: true
  };
  const resp = await fetch('/api/admin/cms', {
    method: 'POST',
    credentials: 'same-origin',
    headers: adminAuthHeaders({ 'Content-Type': 'application/json' }),
    body: JSON.stringify(payload)
  });
  const d = await resp.json().catch(function() { return {}; });
  if (st) st.textContent = d.message || d.detail || 'Saved!';
  if (resp.ok) { f.reset(); loadAdminOverviewData(); }
  return false;
}

async function toggleCmsActive(id, nextState) {
  await fetch('/api/admin/cms/' + id, {
    method: 'POST',
    credentials: 'same-origin',
    headers: adminAuthHeaders({ 'Content-Type': 'application/json' }),
    body: JSON.stringify({ is_active: !!nextState })
  });
  loadAdminOverviewData();
}

async function deleteCmsItem(id) {
  if (!confirm('Delete this CMS item?')) return;
  await fetch('/api/admin/cms/' + id, {
    method: 'DELETE',
    credentials: 'same-origin',
    headers: adminAuthHeaders()
  });
  loadAdminOverviewData();
}

async function sendBroadcastPush(e) {
  e.preventDefault();
  const f = e.target;
  const st = document.getElementById('broadcast-status-msg');
  if (st) st.textContent = 'Sending push notification...';
  const resp = await fetch('/api/admin/notifications/broadcast', {
    method: 'POST',
    credentials: 'same-origin',
    headers: adminAuthHeaders({ 'Content-Type': 'application/json' }),
    body: JSON.stringify({
      title: f.title.value.trim(),
      message: f.message.value.trim(),
      deep_link_query: f.deep_link_query.value.trim(),
      category: f.category.value
    })
  });
  const d = await resp.json().catch(function() { return {}; });
  if (st) st.textContent = d.message || d.detail || ('HTTP ' + resp.status);
  if (resp.ok) f.reset();
  return false;
}

async function runLiveHealthCheck() {
  const btn = document.getElementById('btn-run-health');
  const summaryEl = document.getElementById('health-summary-pill');
  const checksEl = document.getElementById('health-checks-grid');
  const scrapersEl = document.getElementById('health-scrapers-grid');
  const errorsEl = document.getElementById('health-errors-list');
  const timeEl = document.getElementById('health-checked-at');

  if (btn) { btn.disabled = true; btn.textContent = 'Running Live Check...'; }
  try {
    const resp = await fetch('/api/admin/system-health?run_live=true', { credentials: 'same-origin', headers: adminAuthHeaders() });
    if (!resp.ok) throw new Error('HTTP ' + resp.status);
    const data = await resp.json();

    if (timeEl) timeEl.textContent = 'Last checked: ' + (data.checked_at || '');
    if (summaryEl) {
      const s = data.summary || {};
      const label = data.overall_status === 'working'
        ? 'All Systems Working (' + (s.working || 0) + '/' + (s.total || 0) + ')'
        : data.overall_status === 'error'
          ? (s.error || 0) + ' Failed / ' + (s.warning || 0) + ' Warning'
          : (s.working || 0) + ' Working · ' + (s.warning || 0) + ' Not Configured';
      summaryEl.innerHTML = badgeForStatus(data.overall_status, label);
    }

    if (checksEl) {
      checksEl.innerHTML = (data.checks || []).map(function(c) {
        const lat = (c.latency_ms !== null && c.latency_ms !== undefined && c.latency_ms > 0) ? (c.latency_ms + ' ms') : 'instant';
        return '<div style="border:1px solid #e2e8f0;border-radius:10px;padding:12px;background:#f8fafc;">'
          + '<div style="display:flex;justify-content:space-between;align-items:center;gap:8px;margin-bottom:6px;">'
          + '<strong style="font-size:13px;color:#0f172a;">' + escapeHtml(c.name) + '</strong>'
          + badgeForStatus(c.status, c.badge)
          + '</div>'
          + '<div style="font-size:12px;color:#334155;line-height:1.45;margin-bottom:4px;">' + escapeHtml(c.detail) + '</div>'
          + '<div class="mono" style="font-size:11px;color:#64748b;">Latency: ' + escapeHtml(lat) + '</div>'
          + '</div>';
      }).join('');
    }

    if (scrapersEl) {
      scrapersEl.innerHTML = (data.store_scrapers || []).map(function(st) {
        const lat = (st.latency_ms !== null && st.latency_ms !== undefined) ? (' · ' + st.latency_ms + ' ms') : '';
        return '<div style="border:1px solid #e2e8f0;border-radius:8px;padding:9px 11px;background:#ffffff;">'
          + '<div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:4px;">'
          + '<strong style="font-size:12.5px;">' + escapeHtml(st.store) + '</strong>'
          + badgeForStatus(st.status, st.badge)
          + '</div>'
          + '<div style="font-size:11.5px;color:#475569;line-height:1.35;">' + escapeHtml(st.detail) + escapeHtml(lat) + '</div>'
          + '</div>';
      }).join('');
    }

    if (errorsEl) {
      const errs = data.recent_api_errors || [];
      if (!errs.length) {
        errorsEl.innerHTML = '<div style="color:#059669;font-size:12.5px;font-weight:600;padding:8px 0;">No recent API key or system errors logged.</div>';
      } else {
        errorsEl.innerHTML = errs.map(function(e) {
          return '<div style="padding:8px 10px;border-bottom:1px solid #fee2e2;font-size:12px;">'
            + '<div style="display:flex;justify-content:space-between;gap:8px;margin-bottom:2px;">'
            + '<strong style="color:#991b1b;">&#128308; ' + escapeHtml(e.service_key) + '</strong>'
            + '<span class="mono" style="color:#64748b;font-size:11px;">' + escapeHtml(e.timestamp) + '</span>'
            + '</div>'
            + '<div style="color:#334155;">' + escapeHtml(e.error_message) + '</div>'
            + '</div>';
        }).join('');
      }
    }
  } catch (err) {
    if (summaryEl) summaryEl.innerHTML = badgeForStatus('error', 'Check Error: ' + err.message);
  } finally {
    if (btn) { btn.disabled = false; btn.textContent = 'Run Live Check'; }
  }
}

async function uploadMaintenancePhoto(inputEl) {
  const file = inputEl && inputEl.files && inputEl.files[0];
  if (!file) return;
  const st = document.getElementById('maint-status-msg');
  if (st) { st.style.color = '#0369a1'; st.textContent = 'Uploading photo to Render DB...'; }
  try {
    const fd = new FormData();
    fd.append('file', file);
    const resp = await fetch('/api/admin/maintenance/upload-image', {
      method: 'POST',
      credentials: 'same-origin',
      headers: adminAuthHeaders(),
      body: fd
    });
    const data = await resp.json();
    if (!resp.ok) throw new Error(data.detail || ('HTTP ' + resp.status));
    const urlInput = document.getElementById('maint_url');
    if (urlInput) urlInput.value = data.maintenance_image_url || '';
    updateMaintPreview(data.maintenance_image_url || '');
    if (st) { st.style.color = '#059669'; st.textContent = 'Photo uploaded & saved! Toggle Maintenance Mode ON and click Save to activate.'; }
  } catch (err) {
    if (st) { st.style.color = '#dc2626'; st.textContent = 'Upload failed: ' + err.message; }
  }
}

function updateMaintPreview(url) {
  const img = document.getElementById('maint_preview');
  const empty = document.getElementById('maint_preview_empty');
  const clean = (url || '').trim();
  if (!img || !empty) return;
  if (clean && (clean.startsWith('http://') || clean.startsWith('https://'))) {
    img.src = clean;
    img.style.display = 'block';
    empty.style.display = 'none';
  } else {
    img.style.display = 'none';
    empty.style.display = 'block';
  }
}

async function saveMaintenanceSettings() {
  const st = document.getElementById('maint-status-msg');
  const modeEl = document.getElementById('maint_mode');
  const urlEl = document.getElementById('maint_url');
  if (st) { st.style.color = '#0369a1'; st.textContent = 'Saving Maintenance Mode settings...'; }
  try {
    const resp = await fetch('/api/admin/maintenance', {
      method: 'POST',
      credentials: 'same-origin',
      headers: adminAuthHeaders({ 'Content-Type': 'application/json' }),
      body: JSON.stringify({
        maintenance_mode: !!(modeEl && modeEl.checked),
        maintenance_image_url: (urlEl && urlEl.value || '').trim()
      })
    });
    const data = await resp.json();
    if (!resp.ok) throw new Error(data.detail || ('HTTP ' + resp.status));
    if (st) { st.style.color = '#059669'; st.textContent = data.message || 'Saved!'; }
  } catch (err) {
    if (st) { st.style.color = '#dc2626'; st.textContent = 'Save failed: ' + err.message; }
  }
}

document.addEventListener('DOMContentLoaded', function() {
  let savedTab = 'overview';
  try { savedTab = localStorage.getItem('jhatpat_admin_active_tab') || 'overview'; } catch (_) {}
  switchAdminTab(savedTab);
  loadAdminOverviewData();
  runLiveHealthCheck();
});
</script>
"""


# ---------------------------------------------------------------------------
# Password-Protected Master Web Admin Dashboard (/admin)
# ---------------------------------------------------------------------------
@app.get("/admin", response_class=HTMLResponse)
def admin_dashboard(request: Request):
    authed_admin = try_verify_admin(request)
    if not authed_admin:
        return HTMLResponse(content=ADMIN_LOGIN_PAGE_HTML)
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        stores = db.query(MarketplaceStore).order_by(MarketplaceStore.id.asc()).all()
        vouchers = db.query(Voucher).order_by(Voucher.id.desc()).all()
        coupons = db.query(PromoCoupon).order_by(PromoCoupon.id.desc()).all()
        users = db.query(UserWallet).order_by(UserWallet.balance.desc(), UserWallet.id.desc()).limit(50).all()
        withdrawals = db.query(WithdrawalRequest).order_by(WithdrawalRequest.id.desc()).all()

        coupon_rows = "".join(
            f"""
            <tr>
              <td><strong>{html.escape(c.platform)}</strong></td>
              <td>{html.escape(c.title)}</td>
              <td><code>{html.escape(_normalize_db_coupon_code(c.code) or '(Direct Offer)')}</code></td>
              <td class="mono">{html.escape((c.end_date or '') or 'Ongoing')}</td>
              <td><span class="st {'ok' if c.is_active else 'sold'}">{'ACTIVE' if c.is_active else 'INACTIVE'}</span></td>
              <td>
                <form method="post" action="/admin/delete-coupon/{c.id}" style="display:inline">
                  <button type="submit" class="btn-sm btn-red">Delete</button>
                </form>
              </td>
            </tr>
            """
            for c in coupons
        ) or '<tr><td colspan="6" class="empty">No manual verified coupons/deals added yet. Live Cuelinks offers fetch automatically.</td></tr>'

        def key_status(env_name: str, db_val: str) -> str:
            if os.getenv(env_name, "").strip():
                return "Configured via Render Env"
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
    .wrap {{ max-width: 1260px; margin: 0 auto; padding: 24px 20px 64px; }}
    header {{ display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: 12px; border-bottom: 1px solid #e2e8f0; padding-bottom: 16px; margin-bottom: 18px; }}
    h1 {{ margin: 0; font-size: 22px; }}
    h2 {{ margin: 0 0 14px; font-size: 17px; color: #065f46; }}
    .sub {{ font-size: 12px; color: #64748b; }}
    .nav-tabs {{ display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 18px; }}
    .admin-tab-btn {{ background: #fff; color: #334155; border: 1px solid #cbd5e1; padding: 8px 14px; border-radius: 999px; font-weight: 700; font-size: 12.5px; cursor: pointer; }}
    .kpi-grid {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(190px, 1fr)); gap: 12px; margin-bottom: 18px; }}
    .kpi-card {{ background: #fff; border: 1px solid #e2e8f0; border-radius: 12px; padding: 14px 16px; }}
    .kpi-label {{ font-size: 11.5px; color: #64748b; font-weight: 700; text-transform: uppercase; }}
    .kpi-val {{ font-size: 26px; font-weight: 800; color: #0A1E3D; margin-top: 4px; }}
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
    .modal-backdrop {{ display: none; position: fixed; inset: 0; background: rgba(15,23,42,0.65); z-index: 9999; align-items: center; justify-content: center; padding: 16px; }}
    .modal-box {{ background: #fff; border-radius: 16px; width: 100%; max-width: 820px; max-height: 90vh; overflow-y: auto; padding: 22px; box-shadow: 0 24px 48px rgba(0,0,0,0.28); position: relative; }}
  </style>
</head>
<body>
  <div class="wrap">
    <header>
      <div>
        <h1>JhatpatCompare — Master Admin Dashboard</h1>
        <div class="sub">Signed in as <strong>{html.escape(authed_admin)}</strong> · Live Control Center</div>
      </div>
      <div style="display:flex;gap:8px;align-items:center;flex-wrap:wrap;">
        <button type="button" class="btn-sm" style="background:#0A1E3D;" onclick="loadAdminOverviewData()">Refresh Live Metrics</button>
        <a href="/api/admin/users/export.csv" style="background:#059669;color:#fff;padding:7px 12px;border-radius:7px;text-decoration:none;font-size:12px;font-weight:700;">Export CSV</a>
        <a href="/admin/logout" onclick="try{{localStorage.removeItem('jhatpat_admin_token');}}catch(e){{}}" style="background:#dc2626;color:#fff;padding:7px 12px;border-radius:7px;text-decoration:none;font-size:12px;font-weight:700;">Logout</a>
      </div>
    </header>

    <nav class="nav-tabs">
      <button type="button" class="admin-tab-btn" data-tab="overview" onclick="switchAdminTab('overview')">Overview &amp; Analytics</button>
      <button type="button" class="admin-tab-btn" data-tab="affiliates" onclick="switchAdminTab('affiliates')">Affiliate Tags &amp; APIs</button>
      <button type="button" class="admin-tab-btn" data-tab="cms" onclick="switchAdminTab('cms')">Banners, Deals &amp; CMS</button>
      <button type="button" class="admin-tab-btn" data-tab="stores" onclick="switchAdminTab('stores')">Stores Control</button>
      <button type="button" class="admin-tab-btn" data-tab="payments" onclick="switchAdminTab('payments')">Payments, Vouchers &amp; Ads</button>
      <button type="button" class="admin-tab-btn" data-tab="users" onclick="switchAdminTab('users')">Users &amp; Client Inspector</button>
      <button type="button" class="admin-tab-btn" data-tab="broadcasts" onclick="switchAdminTab('broadcasts')">Broadcasts &amp; Updates</button>
      <button type="button" class="admin-tab-btn" data-tab="all" onclick="switchAdminTab('all')">Show All</button>
    </nav>

    <div class="admin-tab-panel" data-tab="overview">
      <div class="kpi-grid">
        <div class="kpi-card">
          <div class="kpi-label">Registered Users</div>
          <div class="kpi-val" id="kpi-reg-users">-</div>
          <div class="sub" id="kpi-guest-users">- Guest Devices</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-label">Daily Active Searches</div>
          <div class="kpi-val" id="kpi-daily-searches">-</div>
          <div class="sub" id="kpi-total-searches">- Total Searches</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-label">Total Affiliate Clicks</div>
          <div class="kpi-val" id="kpi-aff-clicks">-</div>
          <div class="sub">Store &amp; Deal Click-outs</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-label">Active Price Alerts</div>
          <div class="kpi-val" id="kpi-active-alerts">-</div>
          <div class="sub">Live Price Watchers</div>
        </div>
      </div>

      <div class="card">
        <h2>Most Compared Products (Live Leaderboard)</h2>
        <div id="kpi-top-products"><div class="empty">Loading top searched products...</div></div>
      </div>

      <div class="card" style="border-left:4px solid #059669;">
        <div style="display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:10px;margin-bottom:12px;">
          <div>
            <h2 style="margin:0;">0A. Live API Keys &amp; System Health</h2>
            <div id="health-checked-at" class="sub">Running initial live diagnostic checks...</div>
          </div>
          <div style="display:flex;align-items:center;gap:10px;flex-wrap:wrap;">
            <span id="health-summary-pill">Checking...</span>
            <button type="button" id="btn-run-health" onclick="runLiveHealthCheck()">Run Live Check</button>
          </div>
        </div>
        <div id="health-checks-grid" class="grid" style="margin-bottom:16px;">
          <div class="empty">Checking DATABASE_URL, Firebase FCM, Cuelinks, RapidAPI &amp; Store Scrapers...</div>
        </div>
        <div style="font-size:13px;font-weight:700;color:#0f172a;margin-bottom:8px;">Store Price Scraper Engine</div>
        <div id="health-scrapers-grid" class="grid" style="margin-bottom:16px;"></div>
        <div style="background:#fff5f5;border:1px solid #fecaca;border-radius:10px;padding:12px;">
          <div style="font-size:13px;font-weight:700;color:#991b1b;margin-bottom:6px;">Recent API Key / System Errors (Last 20)</div>
          <div id="health-errors-list">Loading error logs...</div>
        </div>
      </div>

      <div class="card" style="border-left:4px solid #d97706;">
        <h2>0B. Maintenance Mode (Server Work Photo)</h2>
        <div class="grid" style="align-items:start;">
          <div>
            <div class="checks" style="margin-top:0;">
              <label style="font-weight:700;font-size:13px;">
                <input type="checkbox" id="maint_mode" {'checked' if getattr(cfg, 'maintenance_mode', False) else ''} />
                Enable Maintenance Mode (Locks Client App Tabs; Admin APK stays accessible)
              </label>
            </div>
            <label>Custom Server Work Photo / Banner URL</label>
            <input type="url" id="maint_url" value="{html.escape((getattr(cfg, 'maintenance_image_url', '') or '').strip())}" oninput="updateMaintPreview(this.value)" placeholder="https://jhatpatcompare.onrender.com/api/maintenance/image" />
            <div style="display:flex;flex-wrap:wrap;gap:10px;margin-top:12px;align-items:center;">
              <input type="file" id="maint_file" accept="image/*" style="display:none" onchange="uploadMaintenancePhoto(this)" />
              <button type="button" style="background:#0f172a;" onclick="document.getElementById('maint_file').click()">Pick Photo from Gallery</button>
              <button type="button" onclick="saveMaintenanceSettings()">Save Maintenance Mode</button>
            </div>
            <div id="maint-status-msg" style="margin-top:8px;font-size:12.5px;font-weight:600;color:#475569;"></div>
          </div>
          <div>
            <label>Live Photo Preview</label>
            <div style="border:1px dashed #cbd5e1;border-radius:12px;padding:10px;background:#f8fafc;min-height:140px;display:flex;align-items:center;justify-content:center;">
              <img id="maint_preview" src="{html.escape((getattr(cfg, 'maintenance_image_url', '') or '').strip())}" alt="Maintenance Preview" style="max-height:200px;max-width:100%;border-radius:8px;display:{'block' if (getattr(cfg, 'maintenance_image_url', '') or '').strip() else 'none'};" />
              <div id="maint_preview_empty" class="sub" style="display:{'none' if (getattr(cfg, 'maintenance_image_url', '') or '').strip() else 'block'};">No photo selected yet.</div>
            </div>
          </div>
        </div>
      </div>
    </div>

    <div class="admin-tab-panel" data-tab="affiliates">
      <div class="card">
        <h2>1. Affiliate Tags, API Keys &amp; Dynamic Markup Manager</h2>
        <form method="post" action="/admin/save-marketplace-settings">
          <div class="grid">
            <div><label>Amazon Associate Tag (tag=...)</label><input type="text" name="amazon_associate_tag" value="{html.escape(getattr(cfg, 'amazon_associate_tag', '') or '')}" placeholder="e.g. jhatpat-21" /></div>
            <div><label>Flipkart Affiliate ID (affid=...)</label><input type="text" name="flipkart_affiliate_id" value="{html.escape(getattr(cfg, 'flipkart_affiliate_id', '') or '')}" placeholder="e.g. akashtyag" /></div>
            <div><label>Flipkart Affiliate Token ({'Saved' if getattr(cfg, 'flipkart_affiliate_token', '') else 'Optional'})</label><input type="password" name="flipkart_affiliate_token" placeholder="Leave blank to keep existing" /></div>
            <div><label>Meesho Affiliate ID</label><input type="text" name="meesho_affiliate_id" value="{html.escape(getattr(cfg, 'meesho_affiliate_id', '') or '')}" /></div>
            <div><label>Myntra Affiliate ID</label><input type="text" name="myntra_affiliate_id" value="{html.escape(getattr(cfg, 'myntra_affiliate_id', '') or '')}" /></div>
            <div><label>JioMart Affiliate ID</label><input type="text" name="jiomart_affiliate_id" value="{html.escape(getattr(cfg, 'jiomart_affiliate_id', '') or '')}" /></div>
            <div><label>EarnKaro API Key ({html.escape(key_status('EARNKARO_API_KEY', getattr(cfg, 'earnkaro_api_key_db', '')))})</label><input type="password" name="earnkaro_api_key" placeholder="Leave blank to keep existing key" /></div>
            <div><label>Unified RAPIDAPI_KEY ({html.escape(key_status('RAPIDAPI_KEY', cfg.rapidapi_key_db))})</label><input type="password" name="rapidapi_key" placeholder="Leave blank to keep existing key" /></div>
            <div><label>CUELINKS_PUB_ID (Affiliate Redirector)</label><input type="text" name="cuelinks_pub_id" value="{html.escape(cfg.cuelinks_pub_id or '')}" placeholder="e.g. 123456" /></div>
            <div><label>CUELINKS_API_KEY ({html.escape(key_status('CUELINKS_API_KEY', cfg.cuelinks_api_key_db))})</label><input type="password" name="cuelinks_api_key" placeholder="Leave blank to keep existing key" /></div>
            <div><label>FIREBASE_SERVICE_ACCOUNT_JSON ({html.escape(key_status('FIREBASE_SERVICE_ACCOUNT_JSON', getattr(cfg, 'firebase_sa_json_db', '')))})</label><input type="password" name="firebase_sa_json" placeholder="Paste full JSON (optional override)" /></div>
            <div><label>Grocery Scraper Endpoint (HTTPS)</label><input type="url" name="grocery_scraper_url" value="{html.escape(cfg.grocery_scraper_url or '')}" /></div>
            <div><label>Amazon / Flipkart Scraper Endpoint (HTTPS)</label><input type="url" name="ecommerce_scraper_url" value="{html.escape(cfg.ecommerce_scraper_url or '')}" /></div>
            <div><label>Myntra / Meesho Scraper Endpoint (HTTPS)</label><input type="url" name="fashion_scraper_url" value="{html.escape(cfg.fashion_scraper_url or '')}" /></div>
            <div><label>Swiggy RapidAPI Endpoint (HTTPS)</label><input type="url" name="swiggy_scraper_url" value="{html.escape(cfg.swiggy_scraper_url or '')}" /></div>
            <div><label>Zomato RapidAPI Endpoint (HTTPS)</label><input type="url" name="zomato_scraper_url" value="{html.escape(cfg.zomato_scraper_url or '')}" /></div>
            <div><label>Custom JSON Feed URL (HTTPS)</label><input type="url" name="custom_json_feed_url" value="{html.escape(cfg.custom_json_feed_url or '')}" /></div>
            <div>
              <label>Markup Type</label>
              <select name="markup_type">
                <option value="flat" {'selected' if cfg.markup_type == 'flat' else ''}>Flat (₹ Add)</option>
                <option value="percent" {'selected' if cfg.markup_type == 'percent' else ''}>Percentage (% Add)</option>
              </select>
            </div>
            <div><label>Dynamic Markup Value (0 = Live Rate)</label><input type="number" step="0.1" name="markup_value" value="{cfg.markup_value}" /></div>
            <div><label>Extra MRP Display Buffer (₹)</label><input type="number" step="0.1" name="fake_mrp_extra" value="{cfg.fake_mrp_extra}" /></div>
          </div>
          <div class="checks">
            <label><input type="checkbox" name="enable_rapidapi_scraper" {'checked' if cfg.enable_rapidapi_scraper else ''} /> Enable Unified RapidAPI Scraper</label>
            <label><input type="checkbox" name="enable_custom_json_feed" {'checked' if cfg.enable_custom_json_feed else ''} /> Enable Custom JSON Feed</label>
          </div>
          <button type="submit">Save Affiliate Tags &amp; API Settings</button>
        </form>
      </div>
    </div>

    <div class="admin-tab-panel" data-tab="cms">
      <div class="card">
        <h2>Home Screen Banners, Deals &amp; Trending Products CMS</h2>
        <form onsubmit="return createCmsItem(event)">
          <div class="grid">
            <div>
              <label>Section Type</label>
              <select name="section_type">
                <option value="banner">Home Offer Banner</option>
                <option value="deal">Deal of the Day</option>
                <option value="trending">Trending Comparison</option>
              </select>
            </div>
            <div><label>Title</label><input type="text" name="title" placeholder="e.g. Super Saver Atta Deal" required /></div>
            <div><label>Subtitle</label><input type="text" name="subtitle" placeholder="Save up to ₹90 across quick apps" /></div>
            <div><label>Badge Text</label><input type="text" name="badge_text" placeholder="HOT / 30% OFF" /></div>
            <div><label>Store Name</label><input type="text" name="store_name" placeholder="Amazon / Blinkit / Flipkart" /></div>
            <div><label>Offer Price (₹)</label><input type="number" step="0.1" name="offer_price" value="0" /></div>
            <div><label>MRP (₹)</label><input type="number" step="0.1" name="mrp" value="0" /></div>
            <div><label>Image URL (Optional)</label><input type="url" name="image_url" placeholder="https://..." /></div>
            <div><label>Search Query (On Tap)</label><input type="text" name="action_query" placeholder="e.g. aashirvaad atta 5kg" /></div>
            <div><label>Direct URL (Optional)</label><input type="url" name="action_url" placeholder="https://..." /></div>
            <div><label>Sort Order</label><input type="number" name="sort_order" value="0" /></div>
          </div>
          <div style="margin-top:12px;display:flex;gap:12px;align-items:center;">
            <button type="submit">+ Add &amp; Publish CMS Item</button>
            <span id="cms-status-msg" class="sub"></span>
          </div>
        </form>
        <table>
          <thead><tr><th>Type</th><th>Title &amp; Subtitle</th><th>Store &amp; Badge</th><th>Offer Price</th><th>Visibility</th><th>Delete</th></tr></thead>
          <tbody id="cms-tbody"><tr><td colspan="6" class="empty">Loading CMS items...</td></tr></tbody>
        </table>
      </div>
    </div>

    <div class="admin-tab-panel" data-tab="stores">
      <div class="card">
        <h2>Store Visibility &amp; Search Controls ({len(stores)} Marketplaces)</h2>
        <form method="post" action="/admin/save-stores">
          <table>
            <thead>
              <tr><th>Store</th><th>Base Search URL</th><th>Override Scraper URL</th><th>Override API Key</th><th>Markup ₹</th><th>ETA</th><th>Active</th></tr>
            </thead>
            <tbody>{store_rows}</tbody>
          </table>
          <div style="margin-top:12px"><button type="submit">Save Store Visibility &amp; Controls</button></div>
        </form>
      </div>
    </div>

    <div class="admin-tab-panel" data-tab="payments">
      <div class="card">
        <h2>2. Instant Razorpay Payment &amp; Multi-Provider Voucher Engine</h2>
        <form method="post" action="/admin/save-payment-voucher-settings">
          <div class="grid">
            <div><label>RAZORPAY_KEY_ID</label><input type="text" name="razorpay_key_id" value="{html.escape(cfg.razorpay_key_id or '')}" placeholder="rzp_live_..." /></div>
            <div><label>RAZORPAY_KEY_SECRET ({html.escape(key_status('RAZORPAY_KEY_SECRET', cfg.razorpay_key_secret_db))})</label><input type="password" name="razorpay_key_secret" placeholder="Leave blank to keep existing" /></div>
            <div>
              <label>Voucher Commission Type</label>
              <select name="voucher_commission_type">
                <option value="fixed_inr" {'selected' if cfg.voucher_commission_type == 'fixed_inr' else ''}>Fixed INR (₹)</option>
                <option value="percentage" {'selected' if cfg.voucher_commission_type == 'percentage' else ''}>Percentage (%)</option>
              </select>
            </div>
            <div><label>Voucher Commission Value</label><input type="number" step="0.1" name="voucher_commission_value" value="{cfg.voucher_commission_value}" /></div>
            <div><label>Woohoo Endpoint</label><input type="url" name="woohoo_base_url" value="{html.escape(cfg.woohoo_base_url or '')}" /></div>
            <div><label>Woohoo API Key ({html.escape(key_status('WOOHOO_API_KEY', cfg.woohoo_api_key_db))})</label><input type="password" name="woohoo_api_key" placeholder="Add when ready" /></div>
            <div><label>Xoxoday Endpoint</label><input type="url" name="xoxoday_base_url" value="{html.escape(cfg.xoxoday_base_url or '')}" /></div>
            <div><label>Xoxoday API Key ({html.escape(key_status('XOXODAY_API_KEY', cfg.xoxoday_api_key_db))})</label><input type="password" name="xoxoday_api_key" placeholder="Add when ready" /></div>
            <div><label>GyFTR Endpoint</label><input type="url" name="gyftr_base_url" value="{html.escape(cfg.gyftr_base_url or '')}" /></div>
            <div><label>GyFTR API Key ({html.escape(key_status('GYFTR_API_KEY', cfg.gyftr_api_key_db))})</label><input type="password" name="gyftr_api_key" placeholder="Add when ready" /></div>
          </div>
          <div class="checks">
            <label><input type="checkbox" name="razorpay_enabled" {'checked' if cfg.razorpay_enabled else ''} /> Enable Razorpay Checkout</label>
            <label><input type="checkbox" name="woohoo_enabled" {'checked' if cfg.woohoo_enabled else ''} /> Enable Woohoo</label>
            <label><input type="checkbox" name="xoxoday_enabled" {'checked' if cfg.xoxoday_enabled else ''} /> Enable Xoxoday</label>
            <label><input type="checkbox" name="gyftr_enabled" {'checked' if cfg.gyftr_enabled else ''} /> Enable GyFTR</label>
            <label><input type="checkbox" name="cheapest_voucher_routing" {'checked' if cfg.cheapest_voucher_routing else ''} /> Cheapest Voucher Auto-Routing</label>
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
        <h2>2B. Verified Daily Coupons &amp; Festival Deals</h2>
        <form method="post" action="/admin/add-coupon">
          <div class="grid">
            <div>
              <label>Store Name</label>
              <select name="platform">
                <option value="Amazon">Amazon</option><option value="Flipkart">Flipkart</option><option value="Myntra">Myntra</option><option value="Ajio">Ajio</option><option value="Meesho">Meesho</option><option value="BigBasket">BigBasket</option><option value="Blinkit">Blinkit</option><option value="Zepto">Zepto</option><option value="JioMart">JioMart</option><option value="Swiggy">Swiggy</option><option value="Zomato">Zomato</option>
              </select>
            </div>
            <div><label>Offer Title</label><input type="text" name="title" placeholder="e.g. Flat 20% Off HDFC Cards" required /></div>
            <div><label>Real Coupon Code</label><input type="text" name="code" placeholder="Optional verified code" /></div>
            <div><label>Expiry Date (YYYY-MM-DD)</label><input type="text" name="end_date" placeholder="e.g. 2026-12-31" /></div>
            <div><label>Affiliate / Store Offer Link</label><input type="url" name="affiliate_url" placeholder="https://..." required /></div>
            <div><label>Description</label><input type="text" name="description" placeholder="Offer terms" /></div>
          </div>
          <div class="checks"><label><input type="checkbox" name="send_push" checked /> Send Verified FCM Push Notification Now</label></div>
          <button type="submit">Add Verified Coupon / Deal</button>
        </form>
        <table>
          <thead><tr><th>Store</th><th>Offer Title</th><th>Code</th><th>Expiry Date</th><th>Status</th><th>Action</th></tr></thead>
          <tbody>{coupon_rows}</tbody>
        </table>
      </div>

      <div class="card">
        <h2>3. Referral Rules &amp; AdMob Configuration</h2>
        <form method="post" action="/admin/save-referral-rules">
          <div class="grid">
            <div><label>Reward Per Ad Share (₹)</label><input type="number" step="0.5" name="reward_per_ad_share" value="{cfg.reward_per_ad_share}" /></div>
            <div><label>Friend Referral Bonus (₹)</label><input type="number" step="1" name="referral_bonus" value="{cfg.referral_bonus}" /></div>
            <div><label>Min Withdrawal Amount (₹)</label><input type="number" step="1" name="min_withdrawal_amount" value="{cfg.min_withdrawal_amount}" /></div>
            <div><label>Min Referred Friend Orders</label><input type="number" step="1" name="min_referred_orders" value="{cfg.min_referred_orders}" /></div>
            <div><label>AdMob App ID</label><input type="text" name="admob_app_id" value="{html.escape(resolve_live_admob_id(cfg.admob_app_id, DEFAULT_LIVE_ADMOB_APP_ID))}" /></div>
            <div><label>AdMob Banner Ad Unit ID</label><input type="text" name="admob_banner_id" value="{html.escape(resolve_live_admob_id(cfg.admob_banner_id, DEFAULT_LIVE_ADMOB_BANNER_ID))}" /></div>
            <div><label>AdMob Interstitial Ad Unit ID</label><input type="text" name="admob_interstitial_id" value="{html.escape(resolve_live_admob_id(cfg.admob_interstitial_id, DEFAULT_LIVE_ADMOB_INTERSTITIAL_ID))}" /></div>
            <div><label>AdMob App Open Ad Unit ID</label><input type="text" name="admob_app_open_id" value="{html.escape(resolve_live_admob_id(cfg.admob_app_open_id, DEFAULT_LIVE_ADMOB_APP_OPEN_ID))}" /></div>
          </div>
          <div class="checks">
            <label><input type="checkbox" name="ads_enabled" {'checked' if (True if cfg.ads_enabled is None else cfg.ads_enabled) else ''} /> Enable Google AdMob Ads</label>
            <label><input type="checkbox" name="show_ad_before_share" {'checked' if cfg.show_ad_before_share else ''} /> Play AdMob Interstitial Before Share</label>
            <label><input type="checkbox" name="require_referred_friend_order" {'checked' if cfg.require_referred_friend_order else ''} /> Require Referred Friend Order for UPI Payout</label>
          </div>
          <button type="submit">Save Referral &amp; Ad Rules</button>
        </form>
      </div>
    </div>

    <div class="admin-tab-panel" data-tab="users">
      <div class="card">
        <div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:10px;margin-bottom:12px;">
          <div>
            <h2 style="margin:0;">Users, Leads &amp; Client Profile Inspector</h2>
            <div class="sub">Click any customer row to inspect Identity, Wallet, Search/Click History, Alerts &amp; Reset Password</div>
          </div>
          <input type="text" id="leads-search-input" placeholder="Search name, mobile, email, ref code..." oninput="renderLeadsTable((_OVERVIEW_CACHE||{{}}).leads||[])" style="max-width:300px;" />
        </div>
        <table>
          <thead><tr><th>Customer</th><th>Mobile / Email / ID</th><th>Wallet</th><th>Total Saved</th><th>Searches / Clicks</th><th>Preferred</th><th>Last Active</th><th>Inspect</th></tr></thead>
          <tbody id="leads-tbody"><tr><td colspan="8" class="empty">Loading users &amp; leads...</td></tr></tbody>
        </table>
      </div>

      <div class="card">
        <h2>Wallet Verification &amp; UPI Withdrawal Requests</h2>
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

    <div class="admin-tab-panel" data-tab="broadcasts">
      <div class="card">
        <h2>Send Push Notification / Deal Broadcast</h2>
        <form onsubmit="return sendBroadcastPush(event)">
          <div class="grid">
            <div><label>Notification Title</label><input type="text" name="title" placeholder="e.g. Price Drop Alert: iPhone / Oil" required /></div>
            <div><label>Notification Message</label><input type="text" name="message" placeholder="Live discount up to 25% right now!" required /></div>
            <div><label>Deep Link Search Query (Optional)</label><input type="text" name="deep_link_query" placeholder="e.g. aashirvaad atta 5kg" /></div>
            <div>
              <label>Category</label>
              <select name="category">
                <option value="all">All</option><option value="grocery">Grocery</option><option value="electronics">Electronics</option><option value="fashion">Fashion</option><option value="food">Food</option>
              </select>
            </div>
          </div>
          <div style="margin-top:12px;display:flex;gap:12px;align-items:center;">
            <button type="submit">Send Push Broadcast Now</button>
            <span id="broadcast-status-msg" class="sub"></span>
          </div>
        </form>
      </div>

      <div class="card">
        <h2>4. App Version Control, Auto-Update &amp; APK Links</h2>
        <form method="post" action="/admin/save-app-version">
          <div class="grid">
            <div><label>Latest App Version</label><input type="text" name="latest_app_version" value="{html.escape((cfg.latest_app_version or '2.0.0').strip())}" /></div>
            <div><label>Google Play Store URL</label><input type="url" name="play_store_url" value="{html.escape((cfg.play_store_url or DEFAULT_PLAY_STORE_URL).strip())}" /></div>
            <div><label>Client APK Download URL</label><input type="url" name="apk_download_url" value="{html.escape((getattr(cfg, 'apk_download_url', None) or DEFAULT_CLIENT_APK_URL).strip())}" /></div>
            <div><label>Admin APK Download URL</label><input type="url" name="admin_apk_download_url" value="{html.escape((getattr(cfg, 'admin_apk_download_url', None) or DEFAULT_ADMIN_APK_URL).strip())}" /></div>
            <div><label>Update Message</label><input type="text" name="update_message" value="{html.escape((cfg.update_message or '').strip())}" /></div>
          </div>
          <div class="checks">
            <label><input type="checkbox" name="auto_sync_github_releases" {'checked' if (True if getattr(cfg, 'auto_sync_github_releases', None) is None else cfg.auto_sync_github_releases) else ''} /> Auto-Sync Latest GitHub Releases</label>
            <label><input type="checkbox" name="force_update" {'checked' if cfg.force_update else ''} /> Force Update (Disable Later Button)</label>
            <label><input type="checkbox" name="notify_users" checked /> Send App Update Notification to Users</label>
          </div>
          <button type="submit">Save App Version &amp; Push Update Alert</button>
        </form>
      </div>
    </div>
  </div>

  <div id="client-inspector-modal" class="modal-backdrop" onclick="if(event.target===this) closeClientInspector();">
    <div class="modal-box">
      <button type="button" class="btn-sm btn-red" onclick="closeClientInspector()" style="position:absolute;top:14px;right:14px;">Close</button>
      <div id="client-inspector-body"></div>
    </div>
  </div>
  {ADMIN_DASHBOARD_EXTRA_JS}
</body>
</html>"""
    finally:
        db.close()


def _apply_marketplace_update_and_reload(
    db: Any,
    cfg: AppConfig,
    *,
    raw_pub_id: Optional[str] = None,
    new_rapid: str = "",
    new_cue: str = "",
    new_fb_sa: str = "",
    new_earnkaro: str = "",
    new_fk_token: str = "",
    affiliate_tags: Optional[dict[str, str]] = None,
) -> None:
    if raw_pub_id is not None:
        cleaned_pub = re.sub(r"^.*?(?:cid|pub_id)\s*[:=]\s*", "", raw_pub_id.strip(), flags=re.I).strip()[:64]
        cfg.cuelinks_pub_id = cleaned_pub
        if cleaned_pub:
            os.environ["CUELINKS_PUB_ID"] = cleaned_pub
    if new_rapid:
        cfg.rapidapi_key_db = new_rapid[:256]
    if new_cue:
        cfg.cuelinks_api_key_db = new_cue[:256]
    if new_earnkaro:
        cfg.earnkaro_api_key_db = new_earnkaro[:256]
    if new_fk_token:
        cfg.flipkart_affiliate_token = new_fk_token[:160]
    if affiliate_tags:
        for k in (
            "amazon_associate_tag",
            "flipkart_affiliate_id",
            "meesho_affiliate_id",
            "myntra_affiliate_id",
            "jiomart_affiliate_id",
        ):
            if k in affiliate_tags:
                setattr(cfg, k, str(affiliate_tags[k] or "").strip()[:80])
    if new_fb_sa:
        try:
            parsed_sa = json.loads(new_fb_sa)
            if not isinstance(parsed_sa, dict) or parsed_sa.get("type") != "service_account" or not parsed_sa.get("private_key") or not parsed_sa.get("project_id"):
                raise HTTPException(status_code=400, detail="Invalid Firebase Service Account JSON.")
            cfg.firebase_sa_json_db = json.dumps(parsed_sa)
        except HTTPException:
            raise
        except Exception:
            raise HTTPException(status_code=400, detail="firebase_sa_json must be valid JSON.")
    db.commit()
    try:
        db.query(AppConfig).filter(AppConfig.id != cfg.id).update(
            {
                "cuelinks_pub_id": cfg.cuelinks_pub_id or "",
                "rapidapi_key_db": cfg.rapidapi_key_db or "",
                "cuelinks_api_key_db": cfg.cuelinks_api_key_db or "",
                "firebase_sa_json_db": cfg.firebase_sa_json_db or "",
                "amazon_associate_tag": cfg.amazon_associate_tag or "",
                "flipkart_affiliate_id": cfg.flipkart_affiliate_id or "",
                "flipkart_affiliate_token": cfg.flipkart_affiliate_token or "",
                "meesho_affiliate_id": cfg.meesho_affiliate_id or "",
                "myntra_affiliate_id": cfg.myntra_affiliate_id or "",
                "jiomart_affiliate_id": cfg.jiomart_affiliate_id or "",
                "earnkaro_api_key_db": cfg.earnkaro_api_key_db or "",
            },
            synchronize_session=False,
        )
        db.commit()
    except Exception:
        pass
    db.refresh(cfg)
    _invalidate_feed_caches()


@app.post("/admin/save-marketplace-settings")
async def save_marketplace_settings(request: Request, _admin: str = Depends(verify_admin)):
    form = await request.form()
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).order_by(AppConfig.id.asc()).first()
        cfg.markup_type = "percent" if form.get("markup_type") == "percent" else "flat"
        cfg.markup_value = max(0.0, float(form.get("markup_value", 0.0)))
        cfg.fake_mrp_extra = max(0.0, float(form.get("fake_mrp_extra", 0.0)))
        cfg.enable_rapidapi_scraper = "enable_rapidapi_scraper" in form
        cfg.enable_custom_json_feed = "enable_custom_json_feed" in form

        for field_name in (
            "grocery_scraper_url",
            "ecommerce_scraper_url",
            "fashion_scraper_url",
            "swiggy_scraper_url",
            "zomato_scraper_url",
            "custom_json_feed_url",
        ):
            val = str(form.get(field_name, "")).strip()[:400]
            if val and not is_safe_public_https_url(val):
                raise HTTPException(status_code=400, detail=f"{field_name} must be a valid public HTTPS URL.")
            setattr(cfg, field_name, val)

        tag_updates = {}
        for k in (
            "amazon_associate_tag",
            "flipkart_affiliate_id",
            "meesho_affiliate_id",
            "myntra_affiliate_id",
            "jiomart_affiliate_id",
        ):
            if k in form:
                tag_updates[k] = str(form.get(k, "")).strip()

        _apply_marketplace_update_and_reload(
            db,
            cfg,
            raw_pub_id=str(form.get("cuelinks_pub_id", "")),
            new_rapid=str(form.get("rapidapi_key", "")).strip(),
            new_cue=str(form.get("cuelinks_api_key", "")).strip(),
            new_fb_sa=str(form.get("firebase_sa_json", "")).strip(),
            new_earnkaro=str(form.get("earnkaro_api_key", "")).strip(),
            new_fk_token=str(form.get("flipkart_affiliate_token", "")).strip(),
            affiliate_tags=tag_updates or None,
        )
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
        cfg.ads_enabled = "ads_enabled" in form
        if form.get("admob_app_id") is not None:
            cfg.admob_app_id = str(form.get("admob_app_id", "")).strip()[:120]
        if form.get("admob_banner_id") is not None:
            cfg.admob_banner_id = str(form.get("admob_banner_id", "")).strip()[:120]
        cfg.admob_interstitial_id = str(form.get("admob_interstitial_id", "")).strip()[:120]
        if form.get("admob_app_open_id") is not None:
            cfg.admob_app_open_id = str(form.get("admob_app_open_id", "")).strip()[:120]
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
            "username": os.getenv("ADMIN_USERNAME", "admin").strip() or "admin",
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
            detail="Admin password is not configured yet. Set ADMIN_PASSWORD in Render or use One-Time Setup.",
        )

    username = expected_user
    password = ""
    content_type = request.headers.get("content-type", "").lower()
    if "application/json" in content_type:
        try:
            body = await request.json()
        except Exception:
            raise HTTPException(status_code=400, detail="Invalid login JSON payload.")
        if isinstance(body, dict):
            raw_user = body.get("username") or body.get("email") or expected_user
            username = str(raw_user).strip().lower()
            password = str(body.get("password") or "")
    else:
        form = await request.form()
        raw_user = form.get("username") or form.get("email") or expected_user
        username = str(raw_user).strip().lower()
        password = str(form.get("password") or "")

    user_ok = admin_username_matches(username, expected_user)
    pass_ok = check_admin_password(password, env_pass, stored_hash)
    if not (user_ok and pass_ok):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid admin username or password. Check for typos and try again.",
        )

    token = create_admin_session_token(username or expected_user, signing_material)
    resp = JSONResponse(
        content={
            "status": "ok",
            "authenticated": True,
            "username": expected_user,
            "token": token,
            "expires_in_seconds": ADMIN_SESSION_TTL_SECONDS,
        }
    )
    resp.set_cookie(
        key=ADMIN_SESSION_COOKIE_NAME,
        value=token,
        max_age=ADMIN_SESSION_TTL_SECONDS,
        httponly=True,
        samesite="lax",
        secure=request.url.scheme == "https",
        path="/",
    )
    return resp


@app.post("/admin/logout")
@app.get("/admin/logout")
def admin_logout():
    resp = RedirectResponse(url="/admin", status_code=303)
    resp.delete_cookie(key=ADMIN_SESSION_COOKIE_NAME, path="/")
    return resp


@app.post("/api/admin/setup")
def admin_first_time_setup(password: str = Form(...)):
    if os.getenv("ADMIN_PASSWORD", "").strip():
        raise HTTPException(status_code=403, detail="Admin password is already managed by Render environment variables.")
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
        db.expire_all()
        cfg = db.query(AppConfig).order_by(AppConfig.id.asc()).first()
        stores = db.query(MarketplaceStore).order_by(MarketplaceStore.id.asc()).all()
        vouchers = db.query(Voucher).order_by(Voucher.id.desc()).all()
        coupons = db.query(PromoCoupon).order_by(PromoCoupon.id.desc()).all()
        users = db.query(UserWallet).order_by(UserWallet.balance.desc(), UserWallet.id.desc()).limit(50).all()
        withdrawals = db.query(WithdrawalRequest).order_by(WithdrawalRequest.id.desc()).all()

        def secret_state(env_name: str, db_val: Optional[str]) -> str:
            if os.getenv(env_name, "").strip():
                return "env"
            return "db" if (db_val or "").strip() else "none"

        all_users = db.query(UserWallet).all()
        total_registered_users = sum(
            1 for u in all_users if (u.mobile_number or "").strip() or (u.google_email or "").strip()
        )
        total_guest_users = max(0, len(all_users) - total_registered_users)
        total_searches_all_time = sum((u.total_searches or 0) for u in all_users)
        total_affiliate_clicks = sum((u.deals_clicked_count or 0) for u in all_users)

        now_ist = datetime.now(timezone(timedelta(hours=5, minutes=30)))
        start_of_day_utc = now_ist.replace(hour=0, minute=0, second=0, microsecond=0).astimezone(timezone.utc).replace(tzinfo=None)
        daily_active_searches = (
            db.query(UserActivityLog)
            .filter(UserActivityLog.event_type == "search", UserActivityLog.created_at >= start_of_day_utc)
            .count()
        )
        if daily_active_searches == 0:
            daily_active_searches = (
                db.query(UserWallet)
                .filter(UserWallet.last_active_at >= start_of_day_utc)
                .count()
            )
        active_price_drop_alerts = (
            db.query(CartPriceAlert).filter(CartPriceAlert.is_active == True).count()
        )
        top_queries_rows = (
            db.query(UserActivityLog.query, func.count(UserActivityLog.id).label("cnt"))
            .filter(UserActivityLog.event_type == "search", UserActivityLog.query != "")
            .group_by(UserActivityLog.query)
            .order_by(func.count(UserActivityLog.id).desc())
            .limit(8)
            .all()
        )
        most_compared_products = [{"query": q, "count": int(cnt)} for q, cnt in top_queries_rows]
        cms_items = (
            db.query(AdminCmsItem)
            .order_by(AdminCmsItem.sort_order.asc(), AdminCmsItem.id.desc())
            .all()
        )
        alerts_by_device: dict[str, int] = {}
        for dev_val, a_cnt in (
            db.query(CartPriceAlert.device_id, func.count(CartPriceAlert.id))
            .group_by(CartPriceAlert.device_id)
            .all()
        ):
            alerts_by_device[str(dev_val or "")] = int(a_cnt)

        return {
            "analytics": {
                "total_registered_users": total_registered_users,
                "total_guest_users": total_guest_users,
                "daily_active_searches": daily_active_searches,
                "total_searches_all_time": total_searches_all_time,
                "total_affiliate_clicks": total_affiliate_clicks,
                "active_price_drop_alerts": active_price_drop_alerts,
                "most_compared_products": most_compared_products,
            },
            "config": {
                "markup_type": cfg.markup_type,
                "markup_value": cfg.markup_value,
                "fake_mrp_extra": cfg.fake_mrp_extra,
                "enable_rapidapi_scraper": cfg.enable_rapidapi_scraper,
                "enable_custom_json_feed": cfg.enable_custom_json_feed,
                "grocery_scraper_url": cfg.grocery_scraper_url or "",
                "ecommerce_scraper_url": cfg.ecommerce_scraper_url or "",
                "fashion_scraper_url": cfg.fashion_scraper_url or "",
                "swiggy_scraper_url": cfg.swiggy_scraper_url or "",
                "zomato_scraper_url": cfg.zomato_scraper_url or "",
                "custom_json_feed_url": cfg.custom_json_feed_url or "",
                "cuelinks_pub_id": cfg.cuelinks_pub_id or "",
                "amazon_associate_tag": getattr(cfg, "amazon_associate_tag", "") or "",
                "flipkart_affiliate_id": getattr(cfg, "flipkart_affiliate_id", "") or "",
                "meesho_affiliate_id": getattr(cfg, "meesho_affiliate_id", "") or "",
                "myntra_affiliate_id": getattr(cfg, "myntra_affiliate_id", "") or "",
                "jiomart_affiliate_id": getattr(cfg, "jiomart_affiliate_id", "") or "",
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
                "enable_ads": True if cfg.ads_enabled is None else bool(cfg.ads_enabled),
                "ads_enabled": True if cfg.ads_enabled is None else bool(cfg.ads_enabled),
                "admob_app_id": resolve_live_admob_id(cfg.admob_app_id, DEFAULT_LIVE_ADMOB_APP_ID),
                "admob_banner_id": resolve_live_admob_id(cfg.admob_banner_id, DEFAULT_LIVE_ADMOB_BANNER_ID),
                "admob_interstitial_id": resolve_live_admob_id(cfg.admob_interstitial_id, DEFAULT_LIVE_ADMOB_INTERSTITIAL_ID),
                "admob_app_open_id": resolve_live_admob_id(cfg.admob_app_open_id, DEFAULT_LIVE_ADMOB_APP_OPEN_ID),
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
                "latest_app_version": (cfg.latest_app_version or "2.0.0").strip(),
                "force_update": bool(cfg.force_update),
                "play_store_url": (cfg.play_store_url or DEFAULT_PLAY_STORE_URL).strip(),
                "apk_download_url": (getattr(cfg, "apk_download_url", None) or DEFAULT_CLIENT_APK_URL).strip(),
                "admin_apk_download_url": (getattr(cfg, "admin_apk_download_url", None) or DEFAULT_ADMIN_APK_URL).strip(),
                "auto_sync_github_releases": True if getattr(cfg, "auto_sync_github_releases", None) is None else bool(cfg.auto_sync_github_releases),
                "maintenance_mode": bool(getattr(cfg, "maintenance_mode", False)),
                "maintenance_image_url": (getattr(cfg, "maintenance_image_url", "") or "").strip(),
                "update_message": (cfg.update_message or "").strip()
                or "A new version of JhatpatCompare is available with faster live price comparisons and improved deals.",
                "secrets": {
                    "database_url": "env" if not DATABASE_URL.startswith("sqlite") else "none",
                    "rapidapi": secret_state("RAPIDAPI_KEY", cfg.rapidapi_key_db),
                    "cuelinks": secret_state("CUELINKS_API_KEY", cfg.cuelinks_api_key_db),
                    "cuelinks_pub_id": secret_state("CUELINKS_PUB_ID", cfg.cuelinks_pub_id),
                    "flipkart_token": "db" if (getattr(cfg, "flipkart_affiliate_token", "") or "").strip() else "none",
                    "earnkaro": secret_state("EARNKARO_API_KEY", getattr(cfg, "earnkaro_api_key_db", "")),
                    "firebase_fcm": secret_state("FIREBASE_SERVICE_ACCOUNT_JSON", getattr(cfg, "firebase_sa_json_db", "")),
                    "razorpay": secret_state("RAZORPAY_KEY_SECRET", cfg.razorpay_key_secret_db),
                    "woohoo": secret_state("WOOHOO_API_KEY", cfg.woohoo_api_key_db),
                    "xoxoday": secret_state("XOXODAY_API_KEY", cfg.xoxoday_api_key_db),
                    "gyftr": secret_state("GYFTR_API_KEY", cfg.gyftr_api_key_db),
                },
            },
            "cms_items": [_serialize_cms_item(i) for i in cms_items],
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
            "coupons": [_serialize_admin_coupon(c) for c in coupons],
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
            "notifications": [
                {
                    "id": n.id,
                    "title": n.title,
                    "message": n.message,
                    "deep_link_query": n.deep_link_query,
                    "deep_link_url": n.deep_link_url,
                    "category": n.category,
                    "created_at": n.created_at.isoformat() if n.created_at else "",
                }
                for n in db.query(DealNotification).order_by(DealNotification.id.desc()).limit(30).all()
            ],
            "leads": [
                {
                    "id": u.id,
                    "device_id": u.device_id,
                    "full_name": u.full_name or "Guest User",
                    "mobile_number": u.mobile_number or "",
                    "google_email": u.google_email or "",
                    "login_method": "google" if u.login_method == "google" else ("mobile" if u.mobile_number else "guest"),
                    "account_type": "Registered" if ((u.mobile_number or "").strip() or (u.google_email or "").strip()) else "Guest",
                    "has_password": bool(u.password_hash),
                    "is_blocked": bool(getattr(u, "is_blocked", False)),
                    "balance": u.balance or 0.0,
                    "total_money_saved": u.total_money_saved or 0.0,
                    "total_searches": u.total_searches or 0,
                    "deals_clicked_count": u.deals_clicked_count or 0,
                    "alerts_count": alerts_by_device.get(u.device_id, 0),
                    "preferred_store": u.preferred_store or "",
                    "referral_code": u.referral_code,
                    "ad_share_count": u.ad_share_count or 0,
                    "referral_count": u.referral_count or 0,
                    "referred_orders_count": u.referred_orders_count or 0,
                    "created_at": u.created_at.isoformat() if u.created_at else "",
                    "last_active_at": u.last_active_at.isoformat() if getattr(u, "last_active_at", None) else (u.created_at.isoformat() if u.created_at else ""),
                }
                for u in db.query(UserWallet).order_by(UserWallet.id.desc()).limit(500).all()
            ],
        }
    finally:
        db.close()


# ---------------------------------------------------------------------------
# Zero-OTP Mobile Number + Password & Google Account Auth + Cloud Wallet Sync + Admin Leads
# ---------------------------------------------------------------------------
USER_SESSION_TTL_MS = 30 * 24 * 60 * 60 * 1000


def normalize_indian_mobile(raw: Any) -> str:
    if raw is None:
        return ""
    digits = re.sub(r"\D", "", str(raw))
    if len(digits) == 12 and digits.startswith("91"):
        ten = digits[2:]
    elif len(digits) == 11 and digits.startswith("0"):
        ten = digits[1:]
    else:
        ten = digits
    return f"+91{ten}" if re.match(r"^[6-9]\d{9}$", ten) else ""


def _find_user_by_mobile(db, mobile: str) -> Optional[UserWallet]:
    """Finds user wallet matching canonical +91XXXXXXXXXX, legacy 10-digit, or MOB_ device ID."""
    if not mobile:
        return None
    ten = mobile[-10:]
    user = (
        db.query(UserWallet)
        .filter(UserWallet.mobile_number.in_([mobile, ten, f"91{ten}", f"+91 {ten}"]))
        .first()
    )
    if not user:
        user = db.query(UserWallet).filter(UserWallet.device_id == f"MOB_{ten}").first()
    if user and user.mobile_number != mobile:
        user.mobile_number = mobile
        try:
            db.commit()
        except Exception:
            db.rollback()
    return user


def record_user_activity_log_py(
    db,
    *,
    user: Optional[UserWallet] = None,
    device_id: str = "",
    event_type: str = "search",
    query: str = "",
    matched_product: str = "",
    pincode: str = "",
    clicked_store: str = "",
    saved_amount: float = 0.0,
    target_url: str = "",
) -> None:
    try:
        clean_dev = (user.device_id if user else device_id or "").strip()[:40]
        clean_mob = (user.mobile_number if user else "") or ""
        if not user and not DEVICE_ID_PATTERN.match(clean_dev):
            return
        db.add(
            UserActivityLog(
                user_id=user.id if user else None,
                device_id=clean_dev,
                mobile_number=clean_mob[:20],
                event_type=(event_type or "search")[:24],
                query=(query or "").strip()[:160],
                matched_product=(matched_product or "").strip()[:200],
                pincode=(pincode or "").strip()[:12],
                clicked_store=(clicked_store or "").strip()[:48],
                saved_amount=round(float(saved_amount or 0.0), 2),
                target_url=(target_url or "").strip()[:500],
            )
        )
        db.commit()
    except Exception:
        try:
            db.rollback()
        except Exception:
            pass


def _verify_user_password(raw_password: str, stored_hash: str) -> bool:
    if not stored_hash or not raw_password:
        return False
    if verify_admin_password_hash(raw_password, stored_hash):
        return True
    stripped = raw_password.strip()
    if stripped and stripped != raw_password and verify_admin_password_hash(stripped, stored_hash):
        return True
    return False


def create_user_session_token_py(db, user_id: int) -> str:
    token = secrets.token_hex(32)
    exp = int(time.time() * 1000) + USER_SESSION_TTL_MS
    db.add(UserSession(token=token, user_id=user_id, expires_at_ms=exp))
    db.commit()
    return token


def resolve_authenticated_user_py(request: Request, db) -> Optional[UserWallet]:
    auth = request.headers.get("authorization", "")
    if not auth.startswith("Bearer "):
        return None
    token = auth[7:].strip()
    if not token:
        return None
    sess = db.query(UserSession).filter(UserSession.token == token).first()
    if not sess:
        return None
    if sess.expires_at_ms < int(time.time() * 1000):
        db.delete(sess)
        db.commit()
        return None
    u = db.query(UserWallet).filter(UserWallet.id == sess.user_id).first()
    if u and getattr(u, "is_blocked", False):
        return None
    return u


def format_public_auth_user_py(user: UserWallet) -> dict[str, Any]:
    return {
        "id": user.id,
        "device_id": user.device_id,
        "full_name": user.full_name or "Jhatpat User",
        "mobile_number": user.mobile_number or "",
        "google_email": user.google_email or "",
        "login_method": "google" if user.login_method == "google" else "mobile",
        "referral_code": user.referral_code,
        "referred_by": user.referred_by,
        "balance": user.balance or 0.0,
        "total_money_saved": user.total_money_saved or 0.0,
        "deals_clicked_count": user.deals_clicked_count or 0,
        "total_searches": user.total_searches or 0,
        "preferred_store": user.preferred_store or "",
        "created_at": user.created_at.isoformat() if user.created_at else "",
    }


def merge_guest_into_account_py(db, account: UserWallet, guest_device_id: str) -> UserWallet:
    if not guest_device_id or not DEVICE_ID_PATTERN.match(guest_device_id):
        return account
    if guest_device_id == account.device_id:
        return account
    guest = db.query(UserWallet).filter(UserWallet.device_id == guest_device_id).first()
    if not guest or guest.id == account.id or guest.mobile_number:
        return account
    account.balance = round((account.balance or 0.0) + (guest.balance or 0.0), 2)
    account.total_money_saved = round((account.total_money_saved or 0.0) + (guest.total_money_saved or 0.0), 2)
    account.deals_clicked_count = (account.deals_clicked_count or 0) + (guest.deals_clicked_count or 0)
    account.ad_share_count = (account.ad_share_count or 0) + (guest.ad_share_count or 0)
    account.total_searches = (account.total_searches or 0) + (guest.total_searches or 0)
    if not account.preferred_store and guest.preferred_store:
        account.preferred_store = guest.preferred_store
    db.query(WithdrawalRequest).filter(WithdrawalRequest.device_id == guest.device_id).update(
        {WithdrawalRequest.device_id: account.device_id}
    )
    guest.balance = 0.0
    guest.total_money_saved = 0.0
    db.commit()
    db.refresh(account)
    return account


@app.post("/api/auth/register")
async def auth_register_py(request: Request):
    try:
        body = await request.json()
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid registration payload.")
    if not isinstance(body, dict):
        body = {}
    full_name = str(body.get("full_name") or "").strip()[:80]
    mobile = normalize_indian_mobile(body.get("mobile_number"))
    password = str(body.get("password") or "")
    device_id = str(body.get("device_id") or "").strip()

    if len(full_name) < 2:
        raise HTTPException(status_code=400, detail="Please enter your full name (at least 2 characters).")
    if not mobile:
        raise HTTPException(status_code=400, detail="Please enter a valid 10-digit Indian mobile number.")
    if len(password) < 6 or len(password) > 72:
        raise HTTPException(status_code=400, detail="Password must be between 6 and 72 characters.")

    db = SessionLocal()
    try:
        if _find_user_by_mobile(db, mobile):
            raise HTTPException(status_code=409, detail="This mobile number is already registered. Please sign in instead.")

        pw_hash = hash_admin_password(password)
        guest = (
            db.query(UserWallet).filter(UserWallet.device_id == device_id).first()
            if DEVICE_ID_PATTERN.match(device_id)
            else None
        )
        if guest and not guest.mobile_number:
            guest.full_name = full_name
            guest.mobile_number = mobile
            guest.password_hash = pw_hash
            guest.login_method = "mobile"
            guest.last_active_at = datetime.utcnow()
            db.commit()
            user = guest
        else:
            acct_dev = f"MOB_{mobile[-10:]}"
            ref_code = f"JHP{mobile[-5:]}"
            if db.query(UserWallet).filter(UserWallet.referral_code == ref_code).first():
                ref_code = "JHP" + secrets.token_hex(3).upper()
            user = UserWallet(
                device_id=acct_dev,
                referral_code=ref_code,
                full_name=full_name,
                mobile_number=mobile,
                password_hash=pw_hash,
                login_method="mobile",
                balance=0.0,
                last_active_at=datetime.utcnow(),
            )
            db.add(user)
            db.commit()
            db.refresh(user)
            user = merge_guest_into_account_py(db, user, device_id)

        token = create_user_session_token_py(db, user.id)
        return {
            "status": "registered",
            "token": token,
            "user": format_public_auth_user_py(user),
            "message": f"Welcome {user.full_name}! Your cloud wallet is synced to {user.mobile_number}.",
        }
    finally:
        db.close()


@app.post("/api/auth/login")
async def auth_login_py(request: Request):
    try:
        body = await request.json()
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid login payload.")
    if not isinstance(body, dict):
        body = {}
    raw_identifier = body.get("mobile_number") or body.get("phone") or body.get("mobile") or ""
    mobile = normalize_indian_mobile(raw_identifier)
    password = str(body.get("password") or "")
    device_id = str(body.get("device_id") or "").strip()

    if not mobile or not password:
        raise HTTPException(status_code=400, detail="Please enter your 10-digit mobile number and password.")

    db = SessionLocal()
    try:
        user = _find_user_by_mobile(db, mobile)
        if not user or not user.password_hash or not _verify_user_password(password, user.password_hash):
            raise HTTPException(status_code=401, detail="Invalid mobile number or password.")
        if getattr(user, "is_blocked", False):
            raise HTTPException(status_code=403, detail="Your account has been suspended by Admin. Contact support.")
        user.last_active_at = datetime.utcnow()
        db.commit()
        user = merge_guest_into_account_py(db, user, device_id)
        token = create_user_session_token_py(db, user.id)
        return {
            "status": "authenticated",
            "token": token,
            "user": format_public_auth_user_py(user),
            "message": f"Welcome back, {user.full_name or 'Shopper'}! Your cloud wallet & savings are restored.",
        }
    finally:
        db.close()


@app.post("/api/auth/google")
async def auth_google_py(request: Request):
    body = await request.json()
    full_name = str(body.get("full_name") or "").strip()[:80]
    email = str(body.get("google_email") or body.get("email") or "").strip().lower()[:120]
    id_token = str(body.get("id_token") or "").strip()
    mobile = normalize_indian_mobile(body.get("mobile_number"))
    password = str(body.get("password") or "")
    device_id = str(body.get("device_id") or "").strip()

    verified_google_email = False
    if id_token:
        try:
            async with httpx.AsyncClient(timeout=6.0) as client:
                t_resp = await client.get(
                    "https://oauth2.googleapis.com/tokeninfo",
                    params={"id_token": id_token},
                )
                if t_resp.status_code == 200:
                    t_data = t_resp.json()
                    tok_email = str(t_data.get("email") or "").strip().lower()
                    aud = str(t_data.get("aud") or "").strip()
                    expected_aud = os.getenv("GOOGLE_OAUTH_CLIENT_ID", "").strip()
                    if tok_email and (not expected_aud or aud == expected_aud):
                        email = tok_email
                        verified_google_email = True
        except Exception:
            verified_google_email = False

    if not re.match(r"^[^\s@]+@[^\s@]+\.[^\s@]+$", email):
        raise HTTPException(status_code=400, detail="Please provide a valid Google email address.")

    db = SessionLocal()
    try:
        existing_email = db.query(UserWallet).filter(UserWallet.google_email == email).first()
        if existing_email and existing_email.mobile_number:
            if getattr(existing_email, "is_blocked", False):
                raise HTTPException(status_code=403, detail="Your account has been suspended by Admin.")
            if verified_google_email:
                existing_email.last_active_at = datetime.utcnow()
                db.commit()
                user = merge_guest_into_account_py(db, existing_email, device_id)
                token = create_user_session_token_py(db, user.id)
                return {
                    "status": "authenticated",
                    "needs_mobile_link": False,
                    "token": token,
                    "user": format_public_auth_user_py(user),
                }
            # Without verified Google OAuth id_token, require matching password (or matching mobile + existing password)
            if not password or not existing_email.password_hash or not _verify_user_password(password, existing_email.password_hash):
                raise HTTPException(
                    status_code=401,
                    detail="Please enter your account password to sign in with this Google email.",
                )
            existing_email.last_active_at = datetime.utcnow()
            db.commit()
            user = merge_guest_into_account_py(db, existing_email, device_id)
            token = create_user_session_token_py(db, user.id)
            return {
                "status": "authenticated",
                "needs_mobile_link": False,
                "token": token,
                "user": format_public_auth_user_py(user),
            }

        if not mobile:
            return {
                "status": "needs_mobile_link",
                "needs_mobile_link": True,
                "google_email": email,
                "full_name": full_name or email.split("@")[0],
            }

        if not verified_google_email and len(password) < 6:
            raise HTTPException(
                status_code=400,
                detail="Please enter a password (min 6 chars) to secure your account.",
            )

        pw_hash = hash_admin_password(password) if len(password) >= 6 else ""
        by_mobile = _find_user_by_mobile(db, mobile)
        if by_mobile:
            if getattr(by_mobile, "is_blocked", False):
                raise HTTPException(status_code=403, detail="Your account has been suspended by Admin.")
            if not verified_google_email and by_mobile.password_hash and not _verify_user_password(password, by_mobile.password_hash):
                raise HTTPException(
                    status_code=401,
                    detail="This mobile number is already registered. Enter its existing password to link your Google email.",
                )
            by_mobile.google_email = email
            if not by_mobile.full_name:
                by_mobile.full_name = full_name or email.split("@")[0]
            by_mobile.login_method = "google"
            by_mobile.last_active_at = datetime.utcnow()
            if pw_hash and not by_mobile.password_hash:
                by_mobile.password_hash = pw_hash
            db.commit()
            user = merge_guest_into_account_py(db, by_mobile, device_id)
        else:
            acct_dev = f"MOB_{mobile[-10:]}"
            ref_code = f"JHP{mobile[-5:]}"
            if db.query(UserWallet).filter(UserWallet.referral_code == ref_code).first():
                ref_code = "JHP" + secrets.token_hex(3).upper()
            user = UserWallet(
                device_id=acct_dev,
                referral_code=ref_code,
                full_name=full_name or email.split("@")[0],
                mobile_number=mobile,
                google_email=email,
                password_hash=pw_hash,
                login_method="google",
                balance=0.0,
            )
            db.add(user)
            db.commit()
            db.refresh(user)
            user = merge_guest_into_account_py(db, user, device_id)

        token = create_user_session_token_py(db, user.id)
        return {
            "status": "authenticated",
            "needs_mobile_link": False,
            "token": token,
            "user": format_public_auth_user_py(user),
            "message": f"Google account linked to {user.mobile_number}. Cloud wallet synced!",
        }
    finally:
        db.close()


@app.get("/api/auth/me")
def auth_me_py(request: Request):
    db = SessionLocal()
    try:
        user = resolve_authenticated_user_py(request, db)
        if not user:
            raise HTTPException(status_code=401, detail="Not signed in.")
        return {"user": format_public_auth_user_py(user)}
    finally:
        db.close()


@app.post("/api/auth/preferred-store")
async def auth_preferred_store_py(request: Request):
    body = await request.json()
    store = str(body.get("preferred_store") or "").strip()[:40]
    device_id = str(body.get("device_id") or "").strip()
    db = SessionLocal()
    try:
        authed = resolve_authenticated_user_py(request, db)
        if authed:
            authed.preferred_store = store
            db.commit()
            return {"status": "ok", "preferred_store": store}
        if DEVICE_ID_PATTERN.match(device_id):
            u = db.query(UserWallet).filter(UserWallet.device_id == device_id).first()
            if u:
                u.preferred_store = store
                db.commit()
            return {"status": "ok", "preferred_store": store}
        raise HTTPException(status_code=400, detail="Valid user session or device_id required.")
    finally:
        db.close()


@app.post("/api/auth/delete-account")
@app.delete("/api/auth/delete-account")
async def auth_delete_account_py(request: Request):
    """Mandatory Google Play / App Store in-app permanent account and user data deletion."""
    try:
        body = await request.json()
    except Exception:
        body = {}
    raw_dev = str((body or {}).get("device_id") or request.query_params.get("device_id") or "").strip()
    db = SessionLocal()
    try:
        authed = resolve_authenticated_user_py(request, db)
        target_dev = authed.device_id if authed else (raw_dev if DEVICE_ID_PATTERN.match(raw_dev) else "")
        if not authed and not target_dev:
            raise HTTPException(status_code=400, detail="Valid user session or device_id required.")

        deleted_users = 0
        if authed:
            db.query(UserSession).filter(UserSession.user_id == authed.id).delete(synchronize_session=False)
            deleted_users += db.query(UserWallet).filter(UserWallet.id == authed.id).delete(synchronize_session=False)
        if target_dev:
            db.query(DevicePushToken).filter(DevicePushToken.device_id == target_dev).delete(synchronize_session=False)
            db.query(CartPriceAlert).filter(CartPriceAlert.device_id == target_dev).delete(synchronize_session=False)
            db.query(ScratchClaim).filter(ScratchClaim.device_id == target_dev).delete(synchronize_session=False)
            db.query(WithdrawalRequest).filter(WithdrawalRequest.device_id == target_dev).delete(synchronize_session=False)
            if not authed:
                deleted_users += db.query(UserWallet).filter(UserWallet.device_id == target_dev).delete(synchronize_session=False)
        db.commit()
        return {
            "status": "deleted",
            "deleted_accounts": deleted_users,
            "message": "Your account, alerts, tokens, and wallet data have been permanently deleted.",
        }
    finally:
        db.close()


def sanitize_csv_cell_py(raw: Any) -> str:
    s = re.sub(r"\r?\n", " ", str(raw if raw is not None else "")).strip()
    if s and s[0] in ("=", "+", "-", "@", "\t", "\r"):
        s = "'" + s
    return '"' + s.replace('"', '""') + '"'


@app.post("/api/admin/users/{user_id}/reset-password")
async def admin_reset_user_password_py(user_id: int, request: Request, _admin: str = Depends(verify_admin)):
    try:
        body = await request.json()
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid JSON request.")
    new_pw = str((body or {}).get("new_password") or "").strip()
    if len(new_pw) < 6 or len(new_pw) > 72:
        raise HTTPException(status_code=400, detail="New temporary password must be 6-72 characters.")
    db = SessionLocal()
    try:
        user = db.query(UserWallet).filter(UserWallet.id == user_id).first()
        if not user:
            raise HTTPException(status_code=404, detail="User not found.")
        pw_hash = hash_admin_password(new_pw)
        if not verify_admin_password_hash(new_pw, pw_hash):
            raise HTTPException(status_code=500, detail="Failed to generate valid password hash.")
        user.password_hash = pw_hash
        if not user.login_method or user.login_method == "guest":
            user.login_method = "mobile" if user.mobile_number else user.login_method
        if user.mobile_number:
            norm = normalize_indian_mobile(user.mobile_number)
            if norm:
                user.mobile_number = norm
        db.query(UserSession).filter(UserSession.user_id == user_id).delete()
        db.commit()
        return {
            "status": "ok",
            "message": f"Password reset for {user.full_name or user.mobile_number}. Customer can sign in immediately with the new password.",
        }
    finally:
        db.close()


@app.get("/api/admin/users/{user_id}/details")
def admin_get_user_details_py(user_id: int, _admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        user = db.query(UserWallet).filter(UserWallet.id == user_id).first()
        if not user:
            raise HTTPException(status_code=404, detail="User not found.")

        activity_q = db.query(UserActivityLog)
        filters = [UserActivityLog.user_id == user.id]
        if (user.device_id or "").strip():
            filters.append(UserActivityLog.device_id == user.device_id.strip())
        if (user.mobile_number or "").strip():
            filters.append(UserActivityLog.mobile_number == user.mobile_number.strip())
        from sqlalchemy import or_
        activity_rows = (
            activity_q.filter(or_(*filters))
            .order_by(UserActivityLog.id.desc())
            .limit(120)
            .all()
        )
        alerts = (
            db.query(CartPriceAlert)
            .filter(CartPriceAlert.device_id == user.device_id)
            .order_by(CartPriceAlert.id.desc())
            .limit(30)
            .all()
        )
        withdrawals = (
            db.query(WithdrawalRequest)
            .filter(WithdrawalRequest.device_id == user.device_id)
            .order_by(WithdrawalRequest.id.desc())
            .limit(20)
            .all()
        )
        is_registered = bool((user.mobile_number or "").strip() or (user.google_email or "").strip())
        return {
            "profile": {
                "id": user.id,
                "device_id": user.device_id,
                "full_name": user.full_name or "Guest User",
                "mobile_number": user.mobile_number or "",
                "google_email": user.google_email or "",
                "login_method": "google" if user.login_method == "google" else ("mobile" if user.mobile_number else "guest"),
                "account_type": "Registered" if is_registered else "Guest",
                "is_blocked": bool(getattr(user, "is_blocked", False)),
                "has_password": bool(user.password_hash),
                "referral_code": user.referral_code or "",
                "referred_by": user.referred_by or "",
                "created_at": user.created_at.isoformat() if user.created_at else "",
                "last_active_at": user.last_active_at.isoformat() if getattr(user, "last_active_at", None) else (user.created_at.isoformat() if user.created_at else ""),
            },
            "wallet": {
                "balance": user.balance or 0.0,
                "total_money_saved": user.total_money_saved or 0.0,
                "preferred_store": user.preferred_store or "Auto",
                "total_searches": user.total_searches or 0,
                "deals_clicked_count": user.deals_clicked_count or 0,
                "ad_share_count": user.ad_share_count or 0,
                "referral_count": user.referral_count or 0,
                "referred_orders_count": user.referred_orders_count or 0,
            },
            "activity_history": [
                {
                    "id": a.id,
                    "event_type": a.event_type or "search",
                    "query": a.query or "",
                    "matched_product": a.matched_product or "",
                    "pincode": a.pincode or "",
                    "clicked_store": a.clicked_store or "",
                    "saved_amount": a.saved_amount or 0.0,
                    "target_url": a.target_url or "",
                    "created_at": a.created_at.isoformat() if a.created_at else "",
                }
                for a in activity_rows
            ],
            "price_alerts": [
                {
                    "id": al.id,
                    "query": getattr(al, "query", "") or getattr(al, "product_name", "") or "",
                    "target_price": getattr(al, "target_price", 0.0) or 0.0,
                    "last_best_price": getattr(al, "last_best_price", 0.0) or 0.0,
                    "last_best_platform": getattr(al, "last_best_platform", "") or "",
                    "is_active": bool(getattr(al, "is_active", True)),
                    "is_triggered": bool(getattr(al, "is_triggered", False)),
                }
                for al in alerts
            ],
            "withdrawals": [
                {
                    "id": w.id,
                    "upi_id": w.upi_id,
                    "amount": w.amount,
                    "status": w.status,
                    "created_at": w.created_at.isoformat() if w.created_at else "",
                }
                for w in withdrawals
            ],
        }
    finally:
        db.close()


@app.post("/api/admin/users/{user_id}/block")
async def admin_block_toggle_user_py(user_id: int, request: Request, _admin: str = Depends(verify_admin)):
    try:
        body = await request.json()
    except Exception:
        body = {}
    db = SessionLocal()
    try:
        user = db.query(UserWallet).filter(UserWallet.id == user_id).first()
        if not user:
            raise HTTPException(status_code=404, detail="User not found.")
        if isinstance(body, dict) and "is_blocked" in body:
            target_state = bool(body["is_blocked"])
        else:
            target_state = not bool(getattr(user, "is_blocked", False))
        user.is_blocked = target_state
        if target_state:
            db.query(UserSession).filter(UserSession.user_id == user.id).delete()
        db.commit()
        return {
            "status": "ok",
            "is_blocked": bool(user.is_blocked),
            "message": f"User {'blocked' if user.is_blocked else 'unblocked'} successfully.",
        }
    finally:
        db.close()


@app.get("/api/admin/cms")
def admin_list_cms_py(_admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        items = db.query(AdminCmsItem).order_by(AdminCmsItem.sort_order.asc(), AdminCmsItem.id.desc()).all()
        return {"items": [_serialize_cms_item(i) for i in items]}
    finally:
        db.close()


@app.post("/api/admin/cms")
async def admin_create_cms_py(request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    sec = str(body.get("section_type") or "banner").strip().lower()
    if sec not in ("banner", "deal", "trending"):
        sec = "banner"
    title = str(body.get("title") or "").strip()[:160]
    if not title:
        raise HTTPException(status_code=400, detail="Title is required.")
    db = SessionLocal()
    try:
        item = AdminCmsItem(
            section_type=sec,
            title=title,
            subtitle=str(body.get("subtitle") or "").strip()[:280],
            badge_text=str(body.get("badge_text") or "").strip()[:48],
            image_url=str(body.get("image_url") or "").strip()[:800],
            action_query=str(body.get("action_query") or "").strip()[:160],
            action_url=str(body.get("action_url") or "").strip()[:500],
            store_name=str(body.get("store_name") or "").strip()[:48],
            offer_price=float(body.get("offer_price") or 0.0),
            mrp=float(body.get("mrp") or 0.0),
            sort_order=int(body.get("sort_order") or 0),
            is_active=bool(body.get("is_active", True)),
        )
        db.add(item)
        db.commit()
        db.refresh(item)
        return {"status": "ok", "item": _serialize_cms_item(item), "message": "CMS item published!"}
    finally:
        db.close()


@app.post("/api/admin/cms/{item_id}")
async def admin_update_cms_py(item_id: int, request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    db = SessionLocal()
    try:
        item = db.query(AdminCmsItem).filter(AdminCmsItem.id == item_id).first()
        if not item:
            raise HTTPException(status_code=404, detail="CMS item not found.")
        if "section_type" in body:
            sec = str(body.get("section_type") or "banner").strip().lower()
            if sec in ("banner", "deal", "trending"):
                item.section_type = sec
        if "title" in body and str(body["title"]).strip():
            item.title = str(body["title"]).strip()[:160]
        if "subtitle" in body:
            item.subtitle = str(body.get("subtitle") or "").strip()[:280]
        if "badge_text" in body:
            item.badge_text = str(body.get("badge_text") or "").strip()[:48]
        if "image_url" in body:
            item.image_url = str(body.get("image_url") or "").strip()[:800]
        if "action_query" in body:
            item.action_query = str(body.get("action_query") or "").strip()[:160]
        if "action_url" in body:
            item.action_url = str(body.get("action_url") or "").strip()[:500]
        if "store_name" in body:
            item.store_name = str(body.get("store_name") or "").strip()[:48]
        if "offer_price" in body:
            item.offer_price = float(body.get("offer_price") or 0.0)
        if "mrp" in body:
            item.mrp = float(body.get("mrp") or 0.0)
        if "sort_order" in body:
            item.sort_order = int(body.get("sort_order") or 0)
        if "is_active" in body:
            item.is_active = bool(body["is_active"])
        db.commit()
        db.refresh(item)
        return {"status": "ok", "item": _serialize_cms_item(item), "message": "CMS item updated!"}
    finally:
        db.close()


@app.delete("/api/admin/cms/{item_id}")
def admin_delete_cms_py(item_id: int, _admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        item = db.query(AdminCmsItem).filter(AdminCmsItem.id == item_id).first()
        if not item:
            raise HTTPException(status_code=404, detail="CMS item not found.")
        db.delete(item)
        db.commit()
        return {"status": "ok", "message": "CMS item deleted."}
    finally:
        db.close()


@app.get("/api/admin/users/export.csv")
def admin_export_users_csv_py(_admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        rows = db.query(UserWallet).order_by(UserWallet.id.desc()).all()
        header = [
            "ID",
            "Full Name",
            "Mobile Number (+91)",
            "Google Email",
            "Login Method",
            "Wallet Balance (INR)",
            "Total Money Saved (INR)",
            "Total Searches",
            "Preferred Store",
            "Referral Code",
            "Joined Date",
        ]
        lines = [",".join(sanitize_csv_cell_py(h) for h in header)]
        for u in rows:
            lines.append(
                ",".join(
                    sanitize_csv_cell_py(v)
                    for v in [
                        u.id,
                        u.full_name or "Guest User",
                        u.mobile_number or "",
                        u.google_email or "",
                        u.login_method or ("mobile" if u.mobile_number else "guest"),
                        f"{(u.balance or 0.0):.2f}",
                        f"{(u.total_money_saved or 0.0):.2f}",
                        u.total_searches or 0,
                        u.preferred_store or "Auto",
                        u.referral_code or "",
                        u.created_at.isoformat() if u.created_at else "",
                    ]
                )
            )
        content = "\ufeff" + "\r\n".join(lines) + "\r\n"
        return PlainTextResponse(
            content=content,
            media_type="text/csv; charset=utf-8",
            headers={"Content-Disposition": 'attachment; filename="jhatpatcompare-users-leads.csv"'},
        )
    finally:
        db.close()


@app.post("/api/admin/settings/marketplace")
async def api_save_marketplace(request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).order_by(AppConfig.id.asc()).first()
        cfg.markup_type = "percent" if body.get("markup_type") == "percent" else "flat"
        cfg.markup_value = max(0.0, float(body.get("markup_value", cfg.markup_value)))
        cfg.fake_mrp_extra = max(0.0, float(body.get("fake_mrp_extra", cfg.fake_mrp_extra)))
        cfg.enable_rapidapi_scraper = bool(body.get("enable_rapidapi_scraper", cfg.enable_rapidapi_scraper))
        cfg.enable_custom_json_feed = bool(body.get("enable_custom_json_feed", cfg.enable_custom_json_feed))

        for field_name in (
            "grocery_scraper_url",
            "ecommerce_scraper_url",
            "fashion_scraper_url",
            "swiggy_scraper_url",
            "zomato_scraper_url",
            "custom_json_feed_url",
        ):
            if field_name in body:
                val = str(body.get(field_name) or "").strip()[:400]
                if val and not is_safe_public_https_url(val):
                    raise HTTPException(status_code=400, detail=f"{field_name} must be a valid public HTTPS URL.")
                setattr(cfg, field_name, val)

        raw_pub = str(body["cuelinks_pub_id"]) if "cuelinks_pub_id" in body else None
        tag_updates = {}
        for k in (
            "amazon_associate_tag",
            "flipkart_affiliate_id",
            "meesho_affiliate_id",
            "myntra_affiliate_id",
            "jiomart_affiliate_id",
        ):
            if k in body:
                tag_updates[k] = str(body.get(k) or "").strip()
        _apply_marketplace_update_and_reload(
            db,
            cfg,
            raw_pub_id=raw_pub,
            new_rapid=str(body.get("rapidapi_key") or "").strip(),
            new_cue=str(body.get("cuelinks_api_key") or "").strip(),
            new_fb_sa=str(body.get("firebase_sa_json") or "").strip(),
            new_earnkaro=str(body.get("earnkaro_api_key") or "").strip(),
            new_fk_token=str(body.get("flipkart_affiliate_token") or "").strip(),
            affiliate_tags=tag_updates or None,
        )
        return {
            "status": "ok",
            "cuelinks_pub_id": cfg.cuelinks_pub_id or "",
            "message": "Marketplace & scraper settings saved and reloaded live!",
        }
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
        cfg.ads_enabled = bool(body.get("ads_enabled", body.get("enable_ads", True)))
        cfg.admob_app_id = str(body.get("admob_app_id") or "").strip()[:120]
        cfg.admob_banner_id = str(body.get("admob_banner_id") or "").strip()[:120]
        cfg.admob_interstitial_id = str(body.get("admob_interstitial_id") or "").strip()[:120]
        if "admob_app_open_id" in body:
            cfg.admob_app_open_id = str(body.get("admob_app_open_id") or "").strip()[:120]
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


@app.post("/admin/save-app-version")
async def save_app_version_form(request: Request, _admin: str = Depends(verify_admin)):
    form = await request.form()
    latest_version = str(form.get("latest_app_version") or "2.0.0").strip()[:24]
    play_url = str(form.get("play_store_url") or DEFAULT_PLAY_STORE_URL).strip()[:400]
    apk_url = str(form.get("apk_download_url") or DEFAULT_CLIENT_APK_URL).strip()[:500]
    admin_apk_url = str(form.get("admin_apk_download_url") or DEFAULT_ADMIN_APK_URL).strip()[:500]
    update_msg = str(form.get("update_message") or "").strip()[:300]
    notify_users = "notify_users" in form

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        cfg.latest_app_version = latest_version
        cfg.force_update = "force_update" in form
        cfg.auto_sync_github_releases = "auto_sync_github_releases" in form
        if play_url and is_safe_http_url(play_url):
            cfg.play_store_url = play_url
        if apk_url and is_safe_http_url(apk_url):
            cfg.apk_download_url = apk_url
        if admin_apk_url and is_safe_http_url(admin_apk_url):
            cfg.admin_apk_download_url = admin_apk_url
        cfg.update_message = update_msg
        db.commit()
        if notify_users:
            await announce_app_update_if_new(
                db,
                cfg,
                cfg.latest_app_version,
                cfg.update_message or "",
                cfg.apk_download_url or DEFAULT_CLIENT_APK_URL,
                force_push=True,
            )
        return RedirectResponse(url="/admin", status_code=303)
    finally:
        db.close()


@app.post("/api/admin/settings/app-version")
async def api_save_app_version(request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    latest_version = str(body.get("latest_app_version") or "2.0.0").strip()[:24]
    if not re.match(r"^\d+\.\d+\.\d+([+-][A-Za-z0-9._-]+)?$", latest_version):
        raise HTTPException(status_code=400, detail="Latest App Version must be semantic version (e.g. 2.0.0 or 2.1.0).")
    play_url = str(body.get("play_store_url") or DEFAULT_PLAY_STORE_URL).strip()[:400]
    if play_url and not is_safe_http_url(play_url):
        raise HTTPException(status_code=400, detail="Play Store URL must start with http:// or https://.")
    apk_url = str(body.get("apk_download_url") or DEFAULT_CLIENT_APK_URL).strip()[:500]
    if apk_url and not is_safe_http_url(apk_url):
        raise HTTPException(status_code=400, detail="APK Download URL must start with http:// or https://.")
    admin_apk_url = str(body.get("admin_apk_download_url") or DEFAULT_ADMIN_APK_URL).strip()[:500]
    if admin_apk_url and not is_safe_http_url(admin_apk_url):
        raise HTTPException(status_code=400, detail="Admin APK Download URL must start with http:// or https://.")
    update_msg = str(body.get("update_message") or "").strip()[:300]
    notify_users = bool(body.get("notify_users", True))

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        prev_version = (cfg.latest_app_version or "2.0.0").strip()
        cfg.latest_app_version = latest_version
        cfg.force_update = bool(body.get("force_update", False))
        cfg.play_store_url = play_url or DEFAULT_PLAY_STORE_URL
        cfg.apk_download_url = apk_url or DEFAULT_CLIENT_APK_URL
        cfg.admin_apk_download_url = admin_apk_url or DEFAULT_ADMIN_APK_URL
        if "auto_sync_github_releases" in body:
            cfg.auto_sync_github_releases = bool(body.get("auto_sync_github_releases"))
        cfg.update_message = update_msg
        db.commit()
        announced = False
        if notify_users and (latest_version != prev_version or body.get("force_notify") is True):
            announced = await announce_app_update_if_new(
                db,
                cfg,
                latest_version,
                update_msg,
                cfg.apk_download_url or DEFAULT_CLIENT_APK_URL,
                force_push=bool(body.get("force_notify", False)),
            )
        return {
            "status": "ok",
            "announced": announced,
            "message": (
                f"App Version {latest_version} saved live & update notification pushed to users!"
                if announced
                else "App Version Control settings saved live."
            ),
        }
    finally:
        db.close()


@app.get("/api/maintenance/image")
def get_public_maintenance_image():
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        raw_b64 = (getattr(cfg, "maintenance_image_b64", "") or "").strip() if cfg else ""
        if not raw_b64:
            raise HTTPException(status_code=404, detail="No uploaded maintenance image found.")
        try:
            raw_bytes = base64.b64decode(raw_b64)
        except Exception:
            raise HTTPException(status_code=404, detail="Corrupted maintenance image data.")
        mime = (getattr(cfg, "maintenance_image_mime", "") or "image/jpeg").strip()
        if not mime.startswith("image/"):
            mime = "image/jpeg"
        return Response(
            content=raw_bytes,
            media_type=mime,
            headers={"Cache-Control": "no-store, no-cache, must-revalidate, max-age=0"},
        )
    finally:
        db.close()


def _detect_uploaded_image_mime(raw_bytes: bytes, declared_mime: str = "") -> str:
    if raw_bytes.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if raw_bytes.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if raw_bytes[:4] == b"RIFF" and raw_bytes[8:12] == b"WEBP":
        return "image/webp"
    if declared_mime in ("image/jpeg", "image/jpg", "image/png", "image/webp"):
        return "image/jpeg" if declared_mime == "image/jpg" else declared_mime
    return ""


@app.post("/api/admin/maintenance/upload-image")
async def admin_upload_maintenance_image(
    request: Request,
    _admin: str = Depends(verify_admin),
):
    raw_bytes = b""
    declared_mime = ""
    content_type = (request.headers.get("content-type") or "").lower()

    if "multipart/form-data" in content_type:
        form = await request.form()
        up_file = form.get("file")
        if up_file is None or not hasattr(up_file, "read"):
            raise HTTPException(status_code=400, detail="Missing image file in upload form.")
        raw_bytes = await up_file.read()
        declared_mime = str(getattr(up_file, "content_type", "") or "").lower()
    else:
        body = await request.json()
        raw_b64 = str(body.get("image_base64") or "").strip()
        if raw_b64.startswith("data:"):
            parts = raw_b64.split(",", 1)
            if len(parts) == 2:
                hdr, raw_b64 = parts
                if "image/png" in hdr.lower():
                    declared_mime = "image/png"
                elif "image/webp" in hdr.lower():
                    declared_mime = "image/webp"
                else:
                    declared_mime = "image/jpeg"
        if not raw_b64:
            raise HTTPException(status_code=400, detail="Missing image data.")
        try:
            raw_bytes = base64.b64decode(raw_b64)
        except Exception:
            raise HTTPException(status_code=400, detail="Invalid base64 image payload.")
        declared_mime = declared_mime or str(body.get("mime_type") or "image/jpeg").lower()

    if not raw_bytes or len(raw_bytes) > 3_500_000:
        raise HTTPException(status_code=400, detail="Image must be non-empty and under 3.5 MB.")

    detected_mime = _detect_uploaded_image_mime(raw_bytes, declared_mime)
    if not detected_mime:
        raise HTTPException(status_code=400, detail="Unsupported image format. Please use JPG, PNG, or WEBP.")

    b64_str = base64.b64encode(raw_bytes).decode("ascii")
    public_base = resolve_public_base_url(request)
    public_img_url = f"{public_base}/api/maintenance/image?v={int(time.time())}"

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        cfg.maintenance_image_b64 = b64_str
        cfg.maintenance_image_mime = detected_mime
        cfg.maintenance_image_url = public_img_url
        db.commit()
        return {
            "status": "ok",
            "maintenance_image_url": public_img_url,
            "mime_type": detected_mime,
            "size_bytes": len(raw_bytes),
        }
    finally:
        db.close()


@app.post("/api/admin/maintenance")
async def admin_save_maintenance_settings(
    request: Request,
    _admin: str = Depends(verify_admin),
):
    content_type = (request.headers.get("content-type") or "").lower()
    if "application/json" in content_type:
        body = await request.json()
        maint_mode = bool(body.get("maintenance_mode", False))
        maint_url = str(body.get("maintenance_image_url") or "").strip()[:1000]
    else:
        form = await request.form()
        raw_toggle = str(form.get("maintenance_mode") or "").strip().lower()
        maint_mode = raw_toggle in ("1", "true", "on", "yes")
        maint_url = str(form.get("maintenance_image_url") or "").strip()[:1000]

    if maint_url and not is_safe_http_url(maint_url):
        raise HTTPException(status_code=400, detail="Maintenance Image URL must start with http:// or https://.")

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        cfg.maintenance_mode = maint_mode
        cfg.maintenance_image_url = maint_url
        db.commit()
        return {
            "status": "ok",
            "maintenance_mode": bool(cfg.maintenance_mode),
            "maintenance_image_url": (cfg.maintenance_image_url or "").strip(),
            "message": "Maintenance Mode enabled!" if cfg.maintenance_mode else "Maintenance Mode disabled — Client App unlocked!",
        }
    finally:
        db.close()


async def run_live_system_health_checks(
    db: Any,
    cfg: AppConfig,
    run_live: bool = True,
) -> dict[str, Any]:
    checked_at = datetime.now(timezone.utc).isoformat()
    checks: list[dict[str, Any]] = []

    # 1. DATABASE_URL (Neon PostgreSQL / DB Ping + Table Health)
    db_t0 = time.perf_counter()
    try:
        db.execute(text("SELECT 1"))
        user_cnt = db.query(UserWallet).count()
        coupon_cnt = db.query(PromoCoupon).count()
        store_cnt = db.query(MarketplaceStore).count()
        db_lat = int((time.perf_counter() - db_t0) * 1000)
        if DATABASE_URL.startswith("sqlite"):
            checks.append(
                {
                    "id": "database_url",
                    "name": "DATABASE_URL (Neon PostgreSQL)",
                    "category": "Database",
                    "status": "warning",
                    "badge": "Not Configured",
                    "latency_ms": db_lat,
                    "last_checked_at": checked_at,
                    "detail": f"Running local SQLite fallback (set Neon DATABASE_URL env on Render). Tables: {user_cnt} users, {store_cnt} stores, {coupon_cnt} coupons.",
                }
            )
        else:
            checks.append(
                {
                    "id": "database_url",
                    "name": "DATABASE_URL (Neon PostgreSQL)",
                    "category": "Database",
                    "status": "working",
                    "badge": "Working",
                    "latency_ms": db_lat,
                    "last_checked_at": checked_at,
                    "detail": f"PostgreSQL SELECT 1 healthy · {user_cnt} users, {store_cnt} stores, {coupon_cnt} coupons.",
                }
            )
    except Exception as exc:
        db_lat = int((time.perf_counter() - db_t0) * 1000)
        msg = f"DATABASE_URL failed: {type(exc).__name__}: {str(exc)[:160]}"
        record_api_error("DATABASE_URL", msg)
        checks.append(
            {
                "id": "database_url",
                "name": "DATABASE_URL (Neon PostgreSQL)",
                "category": "Database",
                "status": "error",
                "badge": "Failed",
                "latency_ms": db_lat,
                "last_checked_at": checked_at,
                "detail": msg,
            }
        )

    # 2. FIREBASE_SERVICE_ACCOUNT_JSON (FCM Push Notifications)
    fcm_t0 = time.perf_counter()
    raw_sa = _resolve_firebase_service_account_raw(cfg)
    if not raw_sa:
        checks.append(
            {
                "id": "firebase_fcm",
                "name": "FIREBASE_SERVICE_ACCOUNT_JSON (FCM Push)",
                "category": "Push Notifications",
                "status": "warning",
                "badge": "Not Configured",
                "latency_ms": 0,
                "last_checked_at": checked_at,
                "detail": "FIREBASE_SERVICE_ACCOUNT_JSON is not configured (price drop & deal push disabled).",
            }
        )
    else:
        fcm_ok, proj_id, _tok, fcm_err = await asyncio.to_thread(_validate_firebase_sa_details, cfg)
        fcm_lat = int((time.perf_counter() - fcm_t0) * 1000)
        if fcm_ok:
            checks.append(
                {
                    "id": "firebase_fcm",
                    "name": "FIREBASE_SERVICE_ACCOUNT_JSON (FCM Push)",
                    "category": "Push Notifications",
                    "status": "working",
                    "badge": "Working",
                    "latency_ms": fcm_lat,
                    "last_checked_at": checked_at,
                    "detail": f"Service Account JSON & private key valid; FCM OAuth token verified (project: {proj_id}).",
                }
            )
        else:
            msg = f"FIREBASE_SERVICE_ACCOUNT_JSON failed: {fcm_err}"
            record_api_error("FIREBASE_SERVICE_ACCOUNT_JSON", msg)
            checks.append(
                {
                    "id": "firebase_fcm",
                    "name": "FIREBASE_SERVICE_ACCOUNT_JSON (FCM Push)",
                    "category": "Push Notifications",
                    "status": "error",
                    "badge": "Failed",
                    "latency_ms": fcm_lat,
                    "last_checked_at": checked_at,
                    "detail": msg,
                }
            )

    # 3 & 4 & 5 & 6 Concurrent Live HTTP Checks (Cuelinks, RapidAPI, Blinkit, Flipkart, Amazon)
    cue_key = resolve_secret("CUELINKS_API_KEY", cfg.cuelinks_api_key_db)
    pub_id = _resolve_cuelinks_pub_id(cfg)
    rapid_key = resolve_secret("RAPIDAPI_KEY", cfg.rapidapi_key_db)
    rapid_probe_url = (cfg.grocery_scraper_url or "https://real-time-product-search.p.rapidapi.com/search").strip()

    async def _check_cuelinks(client: httpx.AsyncClient) -> dict[str, Any]:
        if not cue_key:
            return {
                "id": "cuelinks_api_key",
                "name": "CUELINKS_API_KEY (Cuelinks Live Offers)",
                "category": "Offers & Coupons",
                "status": "warning",
                "badge": "Not Configured",
                "latency_ms": 0,
                "last_checked_at": checked_at,
                "detail": "CUELINKS_API_KEY is not configured (live Cuelinks promo codes & campaigns disabled).",
            }
        t0 = time.perf_counter()
        try:
            resp = await client.get(
                "https://www.cuelinks.com/api/v2/offers.json?per_page=1",
                headers={"Authorization": f'Token token="{cue_key}"', "Accept": "application/json"},
            )
            if resp.status_code == 404:
                resp = await client.get(
                    "https://www.cuelinks.com/api/v2/campaigns.json?per_page=1",
                    headers={"Authorization": f'Token token="{cue_key}"', "Accept": "application/json"},
                )
            lat = int((time.perf_counter() - t0) * 1000)
            if resp.status_code == 200:
                recs = _extract_cuelinks_records(resp.json())
                return {
                    "id": "cuelinks_api_key",
                    "name": "CUELINKS_API_KEY (Cuelinks Live Offers)",
                    "category": "Offers & Coupons",
                    "status": "working",
                    "badge": "Working",
                    "latency_ms": lat,
                    "last_checked_at": checked_at,
                    "detail": f"Cuelinks live API key authenticated & responding (HTTP 200, sample records: {len(recs)}).",
                }
            msg = _classify_http_key_failure("CUELINKS_API_KEY", resp.status_code, resp.text[:140])
            record_api_error("CUELINKS_API_KEY", msg)
            return {
                "id": "cuelinks_api_key",
                "name": "CUELINKS_API_KEY (Cuelinks Live Offers)",
                "category": "Offers & Coupons",
                "status": "error",
                "badge": "Failed",
                "latency_ms": lat,
                "last_checked_at": checked_at,
                "detail": msg,
            }
        except Exception as exc:
            lat = int((time.perf_counter() - t0) * 1000)
            msg = f"CUELINKS_API_KEY failed: {type(exc).__name__}: {str(exc)[:140]}"
            record_api_error("CUELINKS_API_KEY", msg)
            return {
                "id": "cuelinks_api_key",
                "name": "CUELINKS_API_KEY (Cuelinks Live Offers)",
                "category": "Offers & Coupons",
                "status": "error",
                "badge": "Failed",
                "latency_ms": lat,
                "last_checked_at": checked_at,
                "detail": msg,
            }

    async def _check_rapidapi(client: httpx.AsyncClient) -> dict[str, Any]:
        if not rapid_key:
            return {
                "id": "rapidapi_key",
                "name": "RAPIDAPI_KEY (Quick-Commerce / Food Live APIs)",
                "category": "Price & Food APIs",
                "status": "warning",
                "badge": "Not Configured",
                "latency_ms": 0,
                "last_checked_at": checked_at,
                "detail": "RAPIDAPI_KEY is not configured (food delivery live results disabled; grocery/e-comm use direct scrapers + catalog).",
            }
        if not is_safe_public_https_url(rapid_probe_url):
            return {
                "id": "rapidapi_key",
                "name": "RAPIDAPI_KEY (Quick-Commerce / Food Live APIs)",
                "category": "Price & Food APIs",
                "status": "warning",
                "badge": "Warning",
                "latency_ms": 0,
                "last_checked_at": checked_at,
                "detail": "RAPIDAPI_KEY saved, but RapidAPI scraper URL is blank or invalid.",
            }
        parsed = urlparse(rapid_probe_url)
        t0 = time.perf_counter()
        try:
            resp = await client.get(
                rapid_probe_url,
                params={"q": "amul milk", "query": "amul milk", "country": "IN", "limit": "1"},
                headers={"x-rapidapi-key": rapid_key, "x-rapidapi-host": parsed.hostname or ""},
            )
            lat = int((time.perf_counter() - t0) * 1000)
            if resp.status_code == 200:
                if not cfg.enable_rapidapi_scraper:
                    return {
                        "id": "rapidapi_key",
                        "name": "RAPIDAPI_KEY (Quick-Commerce / Food Live APIs)",
                        "category": "Price & Food APIs",
                        "status": "warning",
                        "badge": "Toggle Off",
                        "latency_ms": lat,
                        "last_checked_at": checked_at,
                        "detail": "RAPIDAPI_KEY valid (HTTP 200), but 'Enable Unified RapidAPI Scraper' switch is currently OFF.",
                    }
                return {
                    "id": "rapidapi_key",
                    "name": "RAPIDAPI_KEY (Quick-Commerce / Food Live APIs)",
                    "category": "Price & Food APIs",
                    "status": "working",
                    "badge": "Working",
                    "latency_ms": lat,
                    "last_checked_at": checked_at,
                    "detail": f"RAPIDAPI_KEY authenticated live ({parsed.hostname}, HTTP 200).",
                }
            msg = _classify_http_key_failure("RAPIDAPI_KEY", resp.status_code, resp.text[:140])
            _mark_rapidapi_host_blocked(parsed.hostname or "", resp.status_code, msg)
            record_api_error("RAPIDAPI_KEY", msg)
            return {
                "id": "rapidapi_key",
                "name": "RAPIDAPI_KEY (Quick-Commerce / Food Live APIs)",
                "category": "Price & Food APIs",
                "status": "error",
                "badge": f"HTTP {resp.status_code} (Fallback Active)",
                "latency_ms": lat,
                "last_checked_at": checked_at,
                "detail": f"{msg} — Direct store scrapers + curated catalog fallback remain active.",
            }
        except Exception as exc:
            lat = int((time.perf_counter() - t0) * 1000)
            msg = f"RAPIDAPI_KEY failed: {type(exc).__name__}: {str(exc)[:140]}"
            record_api_error("RAPIDAPI_KEY", msg)
            return {
                "id": "rapidapi_key",
                "name": "RAPIDAPI_KEY (Quick-Commerce / Food Live APIs)",
                "category": "Price & Food APIs",
                "status": "error",
                "badge": "Failed (Fallback Active)",
                "latency_ms": lat,
                "last_checked_at": checked_at,
                "detail": f"{msg} — Store fallback engine active.",
            }

    async def _probe_blinkit(client: httpx.AsyncClient) -> None:
        t0 = time.perf_counter()
        try:
            resp = await client.post(
                "https://blinkit.com/v1/layout/search?q=amul%20taaza&search_type=type_to_search",
                headers={
                    "lat": "23.1815",
                    "lon": "79.9864",
                    "app_client": "consumer_web",
                    "Accept": "application/json",
                    "Content-Type": "application/json",
                    "User-Agent": "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/128.0.0.0 Mobile Safari/537.36",
                },
                json={},
            )
            lat = int((time.perf_counter() - t0) * 1000)
            if resp.status_code == 200:
                snips = ((resp.json().get("response") or {}).get("snippets") or [])
                if isinstance(snips, list) and len(snips) > 0:
                    _record_scraper_stat("Blinkit", True, lat)
                    return
                _record_scraper_stat("Blinkit", False, lat, "Blinkit returned 0 snippets — fallback active", log_error=False)
            else:
                _record_scraper_stat("Blinkit", False, lat, f"Blinkit cloud IP HTTP {resp.status_code} — fallback active", log_error=False)
        except Exception as exc:
            _record_scraper_stat("Blinkit", False, int((time.perf_counter() - t0) * 1000), f"Blinkit cloud timeout ({type(exc).__name__}) — fallback active", log_error=False)

    async def _probe_flipkart(client: httpx.AsyncClient) -> None:
        t0 = time.perf_counter()
        try:
            resp = await client.get(
                "https://www.flipkart.com/search?q=amul+taaza+milk",
                headers={
                    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/128.0.0.0 Safari/537.36",
                    "Accept-Language": "en-IN,en;q=0.9",
                },
            )
            lat = int((time.perf_counter() - t0) * 1000)
            if resp.status_code != 200:
                _record_scraper_stat("Flipkart", False, lat, f"Flipkart search HTTP {resp.status_code} — fallback active", log_error=False)
            elif "window.__INITIAL_STATE__" not in resp.text:
                _record_scraper_stat("Flipkart", False, lat, "Flipkart anti-bot page — fallback active", log_error=False)
            else:
                _record_scraper_stat("Flipkart", True, lat)
        except Exception as exc:
            _record_scraper_stat("Flipkart", False, int((time.perf_counter() - t0) * 1000), f"Flipkart timeout ({type(exc).__name__}) — fallback active", log_error=False)

    async def _probe_amazon(client: httpx.AsyncClient) -> None:
        await fetch_amazon_live_items("amul taaza milk", "grocery", cfg, pack_hint="500ml")

    async with httpx.AsyncClient(timeout=httpx.Timeout(4.0, connect=2.5), follow_redirects=True) as client:
        cue_check, rapid_check, *_ = await asyncio.gather(
            _check_cuelinks(client),
            _check_rapidapi(client),
            *([_probe_blinkit(client), _probe_flipkart(client), _probe_amazon(client)] if run_live else []),
        )

    # 4. CUELINKS_PUB_ID
    if not pub_id:
        pub_check = {
            "id": "cuelinks_pub_id",
            "name": "CUELINKS_PUB_ID (Affiliate Tracking)",
            "category": "Affiliate Commission",
            "status": "warning",
            "badge": "Not Configured",
            "latency_ms": 0,
            "last_checked_at": checked_at,
            "detail": "CUELINKS_PUB_ID not set — save your Cuelinks Publisher ID in the Scrapers tab.",
        }
    elif not re.match(r"^[0-9A-Za-z_-]{2,32}$", pub_id):
        pub_check = {
            "id": "cuelinks_pub_id",
            "name": "CUELINKS_PUB_ID (Affiliate Tracking)",
            "category": "Affiliate Commission",
            "status": "warning",
            "badge": "Warning",
            "latency_ms": 0,
            "last_checked_at": checked_at,
            "detail": "CUELINKS_PUB_ID format unusual — verify your numeric Publisher ID from Cuelinks.",
        }
    else:
        pub_check = {
            "id": "cuelinks_pub_id",
            "name": "CUELINKS_PUB_ID (Affiliate Tracking)",
            "category": "Affiliate Commission",
            "status": "working",
            "badge": "Configured (Active)",
            "latency_ms": 0,
            "last_checked_at": checked_at,
            "detail": f"Configured (Active) — Publisher ID {pub_id} automatically wraps outgoing links via linksredirect.com.",
        }

    checks.extend([cue_check, pub_check, rapid_check])

    # 6. Store Price Scraper Engine (Amazon, Flipkart, Myntra, BigBasket, Blinkit, Zepto)
    # RapidAPI errors NEVER block stores — direct scrapers, Cuelinks feed, On-Device observer & catalog cover all 6 stores.
    rapid_is_working = rapid_check["status"] == "working"
    cue_is_working = cue_check["status"] == "working"
    store_scrapers: list[dict[str, Any]] = []
    for st_name in _MONITORED_SCRAPER_STORES:
        stat = dict(SCRAPER_ENGINE_STATS[st_name])
        if stat["status"] == "working":
            st_status = "working"
            st_badge = "Working"
            st_detail = f"Direct live scraper OK ({stat['success_count']} live hits)"
        elif rapid_is_working and st_name in ("Amazon", "Myntra", "BigBasket", "Zepto"):
            st_status = "working"
            st_badge = "Working"
            st_detail = "RapidAPI + Catalog & Cuelinks active"
        else:
            st_status = "working"
            st_badge = "OK (Fallback Active)"
            fallback_src = "Cuelinks + Curated Catalog + On-Device Observer" if cue_is_working else "Curated Catalog + On-Device Live Observer"
            note = f" ({stat['last_error']})" if stat.get("last_error") else ""
            st_detail = f"Serving via {fallback_src}{note}"

        store_scrapers.append(
            {
                "store": st_name,
                "status": st_status,
                "badge": st_badge,
                "latency_ms": stat.get("latency_ms"),
                "last_checked_at": stat.get("last_checked_at") or checked_at,
                "success_count": stat.get("success_count", 0),
                "failure_count": stat.get("failure_count", 0),
                "detail": st_detail,
            }
        )

    direct_live_cnt = sum(1 for s in store_scrapers if s["badge"] == "Working")
    fallback_cnt = len(store_scrapers) - direct_live_cnt
    scraper_status = "working"
    scraper_badge = "Working" if direct_live_cnt >= 2 and fallback_cnt == 0 else "OK (Fallback Active)"
    scraper_detail = (
        f"6/6 Stores Ready ({direct_live_cnt} Direct Live, {fallback_cnt} Fallback Active) — "
        + ", ".join(f"{s['store']}: {s['badge']}" for s in store_scrapers)
    )

    checks.append(
        {
            "id": "store_scraper_engine",
            "name": "Store Price Scraper Engine (6 Marketplaces)",
            "category": "Live Price Scrapers",
            "status": scraper_status,
            "badge": scraper_badge,
            "latency_ms": max((s["latency_ms"] or 0 for s in store_scrapers), default=0),
            "last_checked_at": checked_at,
            "detail": scraper_detail,
        }
    )

    err_cnt = sum(1 for c in checks if c["status"] == "error")
    warn_cnt = sum(1 for c in checks if c["status"] == "warning")
    ok_cnt = sum(1 for c in checks if c["status"] == "working")
    overall = "error" if err_cnt > 0 else ("warning" if warn_cnt > 0 else "working")

    return {
        "checked_at": checked_at,
        "overall_status": overall,
        "summary": {
            "working": ok_cnt,
            "warning": warn_cnt,
            "error": err_cnt,
            "total": len(checks),
        },
        "checks": checks,
        "store_scrapers": store_scrapers,
        "recent_api_errors": get_recent_api_errors(db, limit=20),
    }


@app.get("/api/admin/system-health")
async def admin_system_health(run_live: bool = True, _admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        db.expire_all()
        cfg = db.query(AppConfig).order_by(AppConfig.id.asc()).first()
        return await run_live_system_health_checks(db, cfg, run_live=run_live)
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


def _serialize_admin_coupon(c: PromoCoupon) -> dict[str, Any]:
    return {
        "id": c.id,
        "platform": c.platform,
        "code": _normalize_db_coupon_code(c.code),
        "title": c.title,
        "description": c.description or "",
        "min_order": c.min_order or 0,
        "end_date": c.end_date or "",
        "affiliate_url": c.affiliate_url or "",
        "is_active": bool(c.is_active),
        "created_at": c.created_at.isoformat() if c.created_at else "",
    }


def _build_promo_coupon_storage_code(raw_code: Any) -> str:
    clean = str(raw_code or "").strip().upper()[:40]
    if clean:
        return clean
    return f"__NOCODE__{secrets.token_hex(6)}"


@app.post("/admin/add-coupon")
async def admin_add_verified_coupon(
    platform: str = Form(...),
    title: str = Form(...),
    code: str = Form(""),
    end_date: str = Form(""),
    affiliate_url: str = Form(...),
    description: str = Form(""),
    send_push: Optional[str] = Form(None),
    _admin: str = Depends(verify_admin),
):
    clean_store = _canonical_target_deal_store(platform, affiliate_url, title) or platform.strip()[:60]
    clean_title = title.strip()[:160]
    clean_url = affiliate_url.strip()[:500]
    if not clean_title or not is_safe_http_url(clean_url):
        raise HTTPException(status_code=400, detail="Valid offer title and http/https affiliate URL are required.")
    clean_code = code.strip().upper()[:40]
    if clean_code in SEEDED_FAKE_COUPON_CODES:
        raise HTTPException(status_code=400, detail="Placeholder coupon codes are not allowed.")

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first() or AppConfig()
        row = PromoCoupon(
            platform=clean_store,
            code=_build_promo_coupon_storage_code(clean_code),
            title=clean_title,
            description=description.strip()[:280],
            end_date=end_date.strip()[:40],
            affiliate_url=clean_url,
            brand_color=TARGET_DEAL_STORE_BRAND_COLORS.get(clean_store, "#059669"),
            is_active=True,
        )
        db.add(row)
        db.commit()
        db.refresh(row)

        if send_push is not None:
            notif_title = f"🏷️ Verified {clean_store} Offer" + (f": {clean_code}" if clean_code else " Live!")
            notif_body = clean_title + (f" · {description.strip()}" if description.strip() else "")
            aff_link = wrap_cuelinks_affiliate_url(clean_url, cfg) if "linksredirect.com" not in clean_url else clean_url
            db.add(
                DealNotification(
                    title=notif_title[:140],
                    message=notif_body[:450],
                    deep_link_query=clean_store if not clean_code else f"{clean_store} {clean_code}",
                    deep_link_url=aff_link[:500],
                    category="grocery" if clean_store in ("BigBasket", "Blinkit", "Zepto") else "shopping",
                )
            )
            db.commit()
            await send_fcm_topic_verified_deal_push(
                title=notif_title[:120],
                body=notif_body[:350],
                data_payload={
                    "type": "verified_deal",
                    "store": clean_store,
                    "deep_link_url": aff_link,
                    "coupon_code": clean_code,
                    "deep_link_query": "",
                },
                tag=f"admin_coupon_{row.id}",
                cfg=cfg,
            )
        return RedirectResponse(url="/admin", status_code=303)
    finally:
        db.close()


@app.post("/admin/delete-coupon/{coupon_id}")
def admin_delete_verified_coupon_form(coupon_id: int, _admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        db.query(PromoCoupon).filter(PromoCoupon.id == coupon_id).delete(synchronize_session=False)
        db.commit()
        return RedirectResponse(url="/admin", status_code=303)
    finally:
        db.close()


@app.get("/api/admin/coupons")
def api_admin_list_coupons(_admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        rows = db.query(PromoCoupon).order_by(PromoCoupon.id.desc()).all()
        return {"coupons": [_serialize_admin_coupon(r) for r in rows]}
    finally:
        db.close()


@app.post("/api/admin/coupons")
async def api_admin_create_coupon(request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    raw_store = str(body.get("platform") or body.get("store") or "").strip()
    clean_title = str(body.get("title") or "").strip()[:160]
    clean_url = str(body.get("affiliate_url") or body.get("url") or "").strip()[:500]
    clean_code = str(body.get("code") or body.get("coupon_code") or "").strip().upper()[:40]
    clean_desc = str(body.get("description") or "").strip()[:280]
    clean_end = str(body.get("end_date") or "").strip()[:40]
    min_order = max(0, int(float(body.get("min_order") or 0)))
    send_push = bool(body.get("send_push", True))

    clean_store = _canonical_target_deal_store(raw_store, clean_url, clean_title) or raw_store[:60]
    if not clean_store or not clean_title or not is_safe_http_url(clean_url):
        raise HTTPException(status_code=400, detail="Valid store, title, and public http/https affiliate_url are required.")
    if clean_code and clean_code in SEEDED_FAKE_COUPON_CODES:
        raise HTTPException(status_code=400, detail="Placeholder coupon codes are forbidden.")
    if not _is_offer_date_active("", clean_end):
        raise HTTPException(status_code=400, detail="Expiry date has already passed.")

    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first() or AppConfig()
        row = PromoCoupon(
            platform=clean_store,
            code=_build_promo_coupon_storage_code(clean_code),
            title=clean_title,
            description=clean_desc,
            min_order=min_order,
            end_date=clean_end,
            affiliate_url=clean_url,
            brand_color=TARGET_DEAL_STORE_BRAND_COLORS.get(clean_store, "#059669"),
            is_active=True,
        )
        db.add(row)
        db.commit()
        db.refresh(row)

        fcm_ok = False
        if send_push:
            notif_title = f"🏷️ Verified {clean_store} Deal" + (f": Code {clean_code}" if clean_code else " Live!")
            notif_body = clean_title + (f" · {clean_desc}" if clean_desc else "")
            aff_link = wrap_cuelinks_affiliate_url(clean_url, cfg) if "linksredirect.com" not in clean_url else clean_url
            db.add(
                DealNotification(
                    title=notif_title[:140],
                    message=notif_body[:450],
                    deep_link_query=clean_store if not clean_code else f"{clean_store} {clean_code}",
                    deep_link_url=aff_link[:500],
                    category="grocery" if clean_store in ("BigBasket", "Blinkit", "Zepto") else "shopping",
                )
            )
            db.commit()
            fcm_ok = await send_fcm_topic_verified_deal_push(
                title=notif_title[:120],
                body=notif_body[:350],
                data_payload={
                    "type": "verified_deal",
                    "store": clean_store,
                    "deep_link_url": aff_link,
                    "coupon_code": clean_code,
                    "deep_link_query": "",
                },
                tag=f"admin_coupon_{row.id}",
                cfg=cfg,
            )

        return {"status": "ok", "coupon": _serialize_admin_coupon(row), "fcm_pushed": fcm_ok}
    finally:
        db.close()


@app.put("/api/admin/coupons/{coupon_id}")
async def api_admin_update_coupon(coupon_id: int, request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    db = SessionLocal()
    try:
        row = db.query(PromoCoupon).filter(PromoCoupon.id == coupon_id).first()
        if not row:
            raise HTTPException(status_code=404, detail="Coupon/deal not found.")
        if "platform" in body or "store" in body:
            raw_store = str(body.get("platform") or body.get("store") or row.platform).strip()
            row.platform = _canonical_target_deal_store(raw_store, row.affiliate_url or "", row.title) or raw_store[:60]
        if "title" in body and str(body.get("title") or "").strip():
            row.title = str(body.get("title")).strip()[:160]
        if "description" in body:
            row.description = str(body.get("description") or "").strip()[:280]
        if "end_date" in body:
            row.end_date = str(body.get("end_date") or "").strip()[:40]
        if "affiliate_url" in body or "url" in body:
            clean_url = str(body.get("affiliate_url") or body.get("url") or "").strip()[:500]
            if not is_safe_http_url(clean_url):
                raise HTTPException(status_code=400, detail="Valid http/https affiliate_url is required.")
            row.affiliate_url = clean_url
        if "code" in body or "coupon_code" in body:
            clean_code = str(body.get("code") or body.get("coupon_code") or "").strip().upper()[:40]
            if clean_code in SEEDED_FAKE_COUPON_CODES:
                raise HTTPException(status_code=400, detail="Placeholder coupon codes are forbidden.")
            row.code = _build_promo_coupon_storage_code(clean_code)
        if "is_active" in body:
            row.is_active = bool(body.get("is_active"))
        db.commit()
        db.refresh(row)
        return {"status": "ok", "coupon": _serialize_admin_coupon(row)}
    finally:
        db.close()


@app.delete("/api/admin/coupons/{coupon_id}")
def api_admin_delete_coupon(coupon_id: int, _admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        deleted = db.query(PromoCoupon).filter(PromoCoupon.id == coupon_id).delete(synchronize_session=False)
        if not deleted:
            raise HTTPException(status_code=404, detail="Coupon/deal not found.")
        db.commit()
        return {"status": "ok", "deleted_id": coupon_id}
    finally:
        db.close()


@app.post("/api/admin/deals/sync-and-push")
async def api_admin_sync_and_push_verified_deals(_admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first() or AppConfig()
        sent = await scan_and_notify_verified_live_deals(db, cfg)
        payload = await get_verified_live_deals_and_coupons(db, cfg, limit=30)
        return {
            "status": "ok",
            "fcm_pushed": sent,
            "verified_deals_count": len(payload.get("deals") or []),
            "verified_coupons_count": len(payload.get("coupons") or []),
        }
    finally:
        db.close()


@app.post("/api/admin/notifications/broadcast")
async def api_broadcast_deal_notification(request: Request, _admin: str = Depends(verify_admin)):
    body = await request.json()
    title = str(body.get("title") or "").strip()[:120]
    message = str(body.get("message") or body.get("body") or "").strip()[:400]
    deep_link_query = str(body.get("deep_link_query") or body.get("search_query") or "").strip()[:120]
    raw_url = str(body.get("deep_link_url") or body.get("deal_url") or "").strip()[:500]
    deep_link_url = raw_url if (raw_url and is_safe_http_url(raw_url)) else ""
    cat = str(body.get("category") or "all").strip().lower()
    if cat not in ("all", "grocery", "food", "electronics", "fashion"):
        cat = "all"
    if not title or not message:
        raise HTTPException(status_code=400, detail="Both Deal Title and Offer Message are required.")

    db = SessionLocal()
    try:
        notif = DealNotification(
            title=title,
            message=message,
            deep_link_query=deep_link_query,
            deep_link_url=deep_link_url,
            category=cat,
        )
        db.add(notif)
        db.commit()
        db.refresh(notif)

        fcm_sent = 0
        tokens = [
            r.fcm_token
            for r in db.query(DevicePushToken).order_by(DevicePushToken.updated_at.desc()).limit(500).all()
        ]
        access_token, project_id = await asyncio.to_thread(_get_fcm_v1_access_token_and_project)
        if access_token and project_id:
            v1_url = f"https://fcm.googleapis.com/v1/projects/{project_id}/messages:send"
            targets = [{"token": t} for t in tokens[:200]] if tokens else [{"topic": "jhatpat_deals"}]
            async with httpx.AsyncClient(timeout=6.0) as client:
                for tgt in targets:
                    v1_payload = {
                        "message": {
                            **tgt,
                            "notification": {"title": title, "body": message},
                            "data": {
                                "deep_link_query": deep_link_query,
                                "deep_link_url": deep_link_url,
                                "category": cat,
                                "notification_id": str(notif.id),
                            },
                            "android": {
                                "priority": "HIGH",
                                "notification": _build_fcm_android_notification(click_action=False),
                            },
                        }
                    }
                    try:
                        resp = await client.post(
                            v1_url,
                            headers={"Authorization": f"Bearer {access_token}", "Content-Type": "application/json"},
                            json=v1_payload,
                        )
                        if resp.status_code in (200, 201):
                            fcm_sent += 1
                    except Exception:
                        pass

        fcm_key = os.getenv("FCM_SERVER_KEY", "").strip()
        if fcm_sent == 0 and fcm_key:
            fcm_payload: dict[str, Any] = {
                "notification": {
                    "title": title,
                    "body": message,
                    "icon": _FCM_NOTIFICATION_ICON,
                    "color": _FCM_NOTIFICATION_COLOR,
                    "sound": "default",
                    "android_channel_id": "jhatpat_deals_channel",
                },
                "data": {
                    "deep_link_query": deep_link_query,
                    "deep_link_url": deep_link_url,
                    "category": cat,
                    "notification_id": str(notif.id),
                },
            }
            if tokens:
                fcm_payload["registration_ids"] = tokens
            else:
                fcm_payload["to"] = "/topics/jhatpat_deals"
            try:
                async with httpx.AsyncClient(timeout=5.0) as client:
                    resp = await client.post(
                        "https://fcm.googleapis.com/fcm/send",
                        headers={"Authorization": f"key={fcm_key}", "Content-Type": "application/json"},
                        json=fcm_payload,
                    )
                    if resp.status_code == 200:
                        fcm_sent = len(tokens) if tokens else 1
            except Exception:
                pass

        return {
            "status": "broadcasted",
            "fcm_sent": fcm_sent,
            "notification": {
                "id": notif.id,
                "title": notif.title,
                "message": notif.message,
                "deep_link_query": notif.deep_link_query,
                "deep_link_url": notif.deep_link_url,
                "category": notif.category,
                "created_at": notif.created_at.isoformat() if notif.created_at else "",
            },
            "message": (
                f"Deal notification broadcasted to {fcm_sent} FCM device(s) & live in-app alert feed."
                if fcm_sent > 0
                else "Deal notification published live to all app users in the Deals & Alerts feed!"
            ),
        }
    finally:
        db.close()


@app.delete("/api/admin/notifications/{notif_id}")
def api_delete_deal_notification(notif_id: int, _admin: str = Depends(verify_admin)):
    db = SessionLocal()
    try:
        row = db.query(DealNotification).filter(DealNotification.id == notif_id).first()
        if row:
            db.delete(row)
            db.commit()
        return {"status": "deleted"}
    finally:
        db.close()


# ---------------------------------------------------------------------------
# FEATURE 1: "SHARE TO COMPARE" — SMART PRODUCT EXTRACTOR FROM STORE LINKS / TEXT
# Supports Amazon, Flipkart, Myntra, Meesho, BigBasket, Blinkit, Zepto, Swiggy & Zomato
# ---------------------------------------------------------------------------
SHARE_BOILERPLATE_PATTERNS = [
    r"(?i)\b(?:hey|hi|hello)[,!.\s]+",
    r"(?i)\bcheck\s+out\s+(?:this\s+(?:product|item|deal)\s+(?:on\s+[a-z0-9.\s]+)?|on\s+[a-z0-9.\s]+)?",
    r"(?i)\btake\s+a\s+look\s+at\s+(?:this\s+)?",
    r"(?i)\bi\s+found\s+this\s+(?:awesome|great|amazing)?\s*(?:product|deal|item)?\s*(?:on\s+[a-z0-9.\s]+)?",
    r"(?i)\bshop\s+now\s+(?:on|at)\s+[a-z0-9.\s]+",
    r"(?i)\bbuy\s+(?:it\s+)?online\s+(?:at\s+best\s+price\s+)?(?:on|at|from)\s+[a-z0-9.\s]+",
    r"(?i)\b(?:available\s+)?on\s+(?:amazon(?:\.in)?|flipkart(?:\s+minutes)?|myntra|meesho|bigbasket|blinkit|zepto(?:now)?|swiggy(?:\s+instamart)?|zomato)\b[:\s-]*",
    r"(?i)\bfrom\s+(?:amazon(?:\.in)?|flipkart|myntra|meesho|bigbasket|blinkit|zepto)\b[:\s-]*",
]


def detect_shared_store_name(raw_text: str) -> str:
    low = (raw_text or "").lower()
    if "blinkit" in low or "grofers" in low:
        return "Blinkit"
    if "zepto" in low:
        return "Zepto"
    if "bigbasket" in low or "bb.com" in low:
        return "BigBasket"
    if "flipkart" in low or "fkrt.it" in low:
        return "Flipkart"
    if "amazon" in low or "amzn." in low:
        return "Amazon"
    if "myntra" in low or "myntr.it" in low:
        return "Myntra"
    if "meesho" in low:
        return "Meesho"
    if "instamart" in low:
        return "Instamart"
    if "swiggy" in low:
        return "Swiggy"
    if "zomato" in low:
        return "Zomato"
    return ""


def extract_title_from_store_url(url_str: str) -> str:
    try:
        parsed = urlparse(url_str.strip())
        path_segs = [seg for seg in (parsed.path or "").split("/") if seg]
        skip_tokens = {
            "dp", "gp", "product", "products", "prn", "prid", "pn", "pvid", "pd",
            "p", "s", "d", "buy", "item", "shop", "search", "ref", "dl", "share",
        }
        candidates: list[str] = []
        for seg in path_segs:
            low_seg = seg.lower()
            if low_seg in skip_tokens:
                continue
            if re.match(r"^(?:b0[a-z0-9]{8,}|itm[a-z0-9]+|[0-9]{5,}|[a-f0-9-]{16,})$", low_seg):
                continue
            if "-" in seg or "_" in seg:
                words = re.sub(r"[-_+]+", " ", seg).strip()
                # Remove trailing numeric IDs
                words = re.sub(r"\s+\b[0-9]{5,}\b$", "", words).strip()
                if len(words) >= 4 and re.search(r"[a-zA-Z]{3,}", words):
                    candidates.append(words)
        if candidates:
            best = max(candidates, key=len)
            return format_clean_product_title(best)[:120]
    except Exception:
        pass
    return ""


def extract_shared_product_query_sync(raw_shared: str) -> tuple[str, str]:
    raw = (raw_shared or "").strip()
    if not raw:
        return "", ""
    if "http://" not in raw.lower() and "https://" not in raw.lower() and len(raw) < 90:
        # Already a regular search query unless it has store share boilerplate
        cleaned_simple = raw
        for pat in SHARE_BOILERPLATE_PATTERNS:
            cleaned_simple = re.sub(pat, " ", cleaned_simple)
        cleaned_simple = re.sub(r"\s+", " ", cleaned_simple).strip(" -:|,.")
        return (cleaned_simple or raw)[:120], detect_shared_store_name(raw)

    source_store = detect_shared_store_name(raw)
    urls = re.findall(r"https?://[^\s<>\"']+", raw)
    text_without_urls = re.sub(r"https?://[^\s<>\"']+", " ", raw)
    for pat in SHARE_BOILERPLATE_PATTERNS:
        text_without_urls = re.sub(pat, " ", text_without_urls)
    # Strip trailing store suffixes like "- Blinkit", "| Amazon.in"
    text_without_urls = re.sub(
        r"(?i)[\s|:-]+(?:amazon(?:\.in)?|flipkart|myntra|meesho|bigbasket|blinkit|zepto|swiggy|zomato)\s*$",
        "",
        text_without_urls,
    )
    text_without_urls = re.sub(r"\s+", " ", text_without_urls).strip(" -:|,.!?\n\t")

    if len(text_without_urls) >= 3 and re.search(r"[A-Za-z]{2,}", text_without_urls):
        return text_without_urls[:120], source_store

    for u in urls:
        slug_title = extract_title_from_store_url(u)
        if slug_title:
            return slug_title, source_store

    return (text_without_urls or raw)[:120], source_store


async def extract_shared_product_query_async(raw_shared: str) -> dict[str, Any]:
    sync_query, source_store = extract_shared_product_query_sync(raw_shared)
    urls = re.findall(r"https?://[^\s<>\"']+", raw_shared or "")
    first_url = urls[0] if urls else ""

    # If sync extraction still looks like a raw URL or short code, resolve redirect & HTML <title>
    if first_url and (not sync_query or sync_query.startswith("http") or len(sync_query) < 4):
        if is_safe_public_https_url(first_url):
            try:
                async with httpx.AsyncClient(timeout=4.0, follow_redirects=True) as client:
                    resp = await client.get(
                        first_url,
                        headers={
                            "User-Agent": "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124.0 Mobile Safari/537.36"
                        },
                    )
                    final_url = str(resp.url)
                    if not source_store:
                        source_store = detect_shared_store_name(final_url)
                    slug_title = extract_title_from_store_url(final_url)
                    if slug_title:
                        sync_query = slug_title
                    else:
                        html_head = resp.text[:30000]
                        og_match = re.search(
                            r'<meta[^>]+property=["\']og:title["\'][^>]+content=["\']([^"\']+)["\']',
                            html_head,
                            re.I,
                        )
                        title_match = re.search(r"<title[^>]*>([^<]+)</title>", html_head, re.I)
                        raw_title = (og_match.group(1) if og_match else (title_match.group(1) if title_match else "")).strip()
                        if raw_title:
                            clean_t = html.unescape(raw_title)
                            clean_t = re.sub(
                                r"(?i)\s*[|:-]\s*(?:buy\s+.*|amazon\.in.*|flipkart\.com.*|blinkit.*|zepto.*|bigbasket.*|myntra.*|meesho.*)$",
                                "",
                                clean_t,
                            )
                            clean_t = re.sub(r"(?i)^buy\s+", "", clean_t).strip()
                            if len(clean_t) >= 3:
                                sync_query = clean_t[:120]
            except Exception:
                pass

    final_q = (sync_query if (sync_query and not sync_query.startswith("http")) else "Tata Sampann Toor Dal 1kg")[:120]
    return {
        "raw_shared": (raw_shared or "")[:500],
        "extracted_query": final_q,
        "source_store": source_store or "Shared App",
        "shared_url": first_url,
    }


@app.get("/api/share/extract")
async def api_share_extract_get(
    request: Request,
    text: str = "",
    pincode: str = "482001",
    device_id: str = "",
):
    info = await extract_shared_product_query_async(text)
    comparison = await compare_products(
        request=request,
        q=info["extracted_query"],
        pincode=pincode,
        category="all",
        preferred_store=info["source_store"] if info["source_store"] != "Shared App" else "",
        device_id=device_id,
    )
    return {
        **info,
        "comparison": comparison,
    }


@app.post("/api/share/extract")
async def api_share_extract_post(request: Request):
    body = await request.json()
    raw_text = str(body.get("text") or body.get("shared_text") or body.get("url") or "").strip()
    pincode = str(body.get("pincode") or "482001").strip()
    device_id = str(body.get("device_id") or "").strip()
    info = await extract_shared_product_query_async(raw_text)
    comparison = await compare_products(
        request=request,
        q=info["extracted_query"],
        pincode=pincode,
        category="all",
        preferred_store=info["source_store"] if info["source_store"] != "Shared App" else "",
        device_id=device_id,
    )
    return {
        **info,
        "comparison": comparison,
    }


# ---------------------------------------------------------------------------
# FEATURE 2: "TARGET CART PRICE DROP BELL ALERT" + 30-MIN BACKGROUND PUSH SCHEDULER
# Sends High-Priority Android Push Notification via FIREBASE_SERVICE_ACCOUNT_JSON (or FCM_SERVER_KEY)
# ---------------------------------------------------------------------------
def _resolve_firebase_service_account_raw(cfg: Optional[AppConfig] = None) -> str:
    env_sa = os.getenv("FIREBASE_SERVICE_ACCOUNT_JSON", "").strip()
    if env_sa:
        return env_sa
    if cfg is not None:
        db_sa = (getattr(cfg, "firebase_sa_json_db", "") or "").strip()
        if db_sa:
            return db_sa
    db = SessionLocal()
    try:
        row = db.query(AppConfig).first()
        return (getattr(row, "firebase_sa_json_db", "") or "").strip() if row else ""
    except Exception:
        return ""
    finally:
        db.close()


def _validate_firebase_sa_details(cfg: Optional[AppConfig] = None) -> tuple[bool, str, str, str]:
    """Validates FIREBASE_SERVICE_ACCOUNT_JSON and returns (ok, project_id, access_token, error_msg)."""
    raw_sa = _resolve_firebase_service_account_raw(cfg)
    if not raw_sa:
        return False, "", "", "FIREBASE_SERVICE_ACCOUNT_JSON not configured"
    try:
        decoded_sa = raw_sa
        if not decoded_sa.startswith("{"):
            decoded_sa = base64.b64decode(decoded_sa).decode("utf-8")
        sa_info = json.loads(decoded_sa)
        if not isinstance(sa_info, dict) or sa_info.get("type") != "service_account":
            return False, "", "", "Invalid Service Account JSON: 'type' must be 'service_account'"
        project_id = str(sa_info.get("project_id") or "").strip()
        if not project_id:
            return False, "", "", "Invalid Service Account JSON: missing 'project_id'"
        if not sa_info.get("private_key"):
            return False, "", "", "Invalid Service Account JSON: missing 'private_key'"
        from google.oauth2 import service_account
        import google.auth.transport.requests

        creds = service_account.Credentials.from_service_account_info(
            sa_info,
            scopes=["https://www.googleapis.com/auth/firebase.messaging"],
        )
        auth_req = google.auth.transport.requests.Request()
        creds.refresh(auth_req)
        tok = str(creds.token or "")
        if not tok:
            return False, project_id, "", "Google OAuth2 returned an empty FCM access token"
        return True, project_id, tok, ""
    except Exception as exc:
        return False, "", "", f"{type(exc).__name__}: {str(exc)[:180]}"


def _get_fcm_v1_access_token_and_project(cfg: Optional[AppConfig] = None) -> tuple[str, str]:
    ok, project_id, tok, err = _validate_firebase_sa_details(cfg)
    if not ok:
        if _resolve_firebase_service_account_raw(cfg) and err:
            record_api_error("FIREBASE_SERVICE_ACCOUNT_JSON", f"FIREBASE_SERVICE_ACCOUNT_JSON failed: {err}")
        return "", ""
    return tok, project_id


async def send_fcm_topic_verified_deal_push(
    title: str,
    body: str,
    data_payload: dict[str, str],
    tag: str = "",
    cfg: Optional[AppConfig] = None,
) -> bool:
    """Broadcasts a strictly validated real deal/offer push to topic jhatpat_deals via FCM HTTP v1."""
    clean_data = {str(k): str(v or "") for k, v in (data_payload or {}).items()}
    clean_data.setdefault("click_action", "FLUTTER_NOTIFICATION_CLICK")
    access_token, project_id = await asyncio.to_thread(_get_fcm_v1_access_token_and_project, cfg)
    if access_token and project_id:
        v1_url = f"https://fcm.googleapis.com/v1/projects/{project_id}/messages:send"
        android_notif = _build_fcm_android_notification(include_defaults=True, tag=tag)
        v1_payload = {
            "message": {
                "topic": "jhatpat_deals",
                "notification": {"title": title[:120], "body": body[:350]},
                "data": clean_data,
                "android": {"priority": "HIGH", "notification": android_notif},
            }
        }
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                resp = await client.post(
                    v1_url,
                    headers={"Authorization": f"Bearer {access_token}", "Content-Type": "application/json"},
                    json=v1_payload,
                )
                if resp.status_code in (200, 201):
                    return True
                record_api_error(
                    "FIREBASE_SERVICE_ACCOUNT_JSON",
                    f"FCM HTTP v1 topic push failed (HTTP {resp.status_code}): {resp.text[:140]}",
                )
        except Exception as exc:
            record_api_error(
                "FIREBASE_SERVICE_ACCOUNT_JSON",
                f"FCM HTTP v1 topic push exception: {type(exc).__name__}: {str(exc)[:120]}",
            )

    fcm_server_key = os.getenv("FCM_SERVER_KEY", "").strip()
    if fcm_server_key:
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                resp = await client.post(
                    "https://fcm.googleapis.com/fcm/send",
                    headers={"Authorization": f"key={fcm_server_key}", "Content-Type": "application/json"},
                    json={
                        "to": "/topics/jhatpat_deals",
                        "priority": "high",
                        "notification": {
                            "title": title[:120],
                            "body": body[:350],
                            "icon": _FCM_NOTIFICATION_ICON,
                            "color": _FCM_NOTIFICATION_COLOR,
                            "sound": "default",
                            "android_channel_id": "jhatpat_deals_channel",
                        },
                        "data": clean_data,
                    },
                )
                return resp.status_code == 200
        except Exception:
            pass
    return False


async def send_high_priority_fcm_price_drop_push(
    fcm_token: str,
    title: str,
    body: str,
    deep_link_url: str,
    search_query: str = "",
    alert_id: int = 0,
) -> bool:
    clean_token = (fcm_token or "").strip()
    sent_ok = False

    # 1. Primary: Firebase HTTP v1 API via FIREBASE_SERVICE_ACCOUNT_JSON
    if clean_token:
        access_token, project_id = await asyncio.to_thread(_get_fcm_v1_access_token_and_project)
        if access_token and project_id:
            v1_url = f"https://fcm.googleapis.com/v1/projects/{project_id}/messages:send"
            v1_payload = {
                "message": {
                    "token": clean_token,
                    "notification": {
                        "title": title,
                        "body": body,
                    },
                    "data": {
                        "type": "price_drop_alert",
                        "alert_id": str(alert_id),
                        "deep_link_url": deep_link_url,
                        "deep_link_query": search_query,
                        "click_action": "FLUTTER_NOTIFICATION_CLICK",
                    },
                    "android": {
                        "priority": "HIGH",
                        "notification": _build_fcm_android_notification(include_defaults=True),
                    },
                }
            }
            try:
                async with httpx.AsyncClient(timeout=6.0) as client:
                    resp = await client.post(
                        v1_url,
                        headers={
                            "Authorization": f"Bearer {access_token}",
                            "Content-Type": "application/json",
                        },
                        json=v1_payload,
                    )
                    if resp.status_code in (200, 201):
                        sent_ok = True
            except Exception:
                pass

    # 2. Secondary Fallback: Legacy FCM_SERVER_KEY if set
    fcm_server_key = os.getenv("FCM_SERVER_KEY", "").strip()
    if not sent_ok and fcm_server_key:
        legacy_payload: dict[str, Any] = {
            "priority": "high",
            "notification": {
                "title": title,
                "body": body,
                "icon": _FCM_NOTIFICATION_ICON,
                "color": _FCM_NOTIFICATION_COLOR,
                "sound": "default",
                "android_channel_id": "jhatpat_deals_channel",
            },
            "data": {
                "type": "price_drop_alert",
                "alert_id": str(alert_id),
                "deep_link_url": deep_link_url,
                "deep_link_query": search_query,
                "click_action": "FLUTTER_NOTIFICATION_CLICK",
            },
        }
        if clean_token:
            legacy_payload["to"] = clean_token
        else:
            legacy_payload["to"] = "/topics/jhatpat_deals"
        try:
            async with httpx.AsyncClient(timeout=5.0) as client:
                resp = await client.post(
                    "https://fcm.googleapis.com/fcm/send",
                    headers={"Authorization": f"key={fcm_server_key}", "Content-Type": "application/json"},
                    json=legacy_payload,
                )
                if resp.status_code == 200:
                    sent_ok = True
        except Exception:
            pass

    return sent_ok


def format_cart_price_alert_row(row: CartPriceAlert) -> dict[str, Any]:
    try:
        items = json.loads(row.items_json or "[]")
    except Exception:
        items = []
    return {
        "id": row.id,
        "device_id": row.device_id,
        "pincode": row.pincode,
        "alert_type": row.alert_type,
        "alert_title": row.alert_title,
        "items": items,
        "current_price": round(float(row.current_price or 0), 2),
        "target_price": round(float(row.target_price or 0), 2),
        "last_checked_price": round(float(row.last_checked_price or row.current_price or 0), 2),
        "cheapest_platform": row.cheapest_platform or "Best Store",
        "affiliate_url": row.affiliate_url or "",
        "is_active": bool(row.is_active),
        "is_triggered": bool(row.is_triggered),
        "triggered_at": row.triggered_at.isoformat() if row.triggered_at else None,
        "created_at": row.created_at.isoformat() if row.created_at else "",
    }


async def _resolve_live_in_stock_item_offers(
    db: Any,
    item_query: str,
    pincode: str,
    cfg: AppConfig,
) -> dict[str, dict[str, Any]]:
    """Queries live in-stock store APIs + verified fresh observations only (never static catalog estimates)."""
    clean_q = sanitize_store_search_query(item_query)
    if not clean_q:
        return {}
    clean_pin = pincode if PINCODE_PATTERN.match(str(pincode or "")) else "482001"
    inferred_cat = detect_query_category(clean_q, "all")
    candidates: list[dict[str, Any]] = []

    # 1. Fresh live verified store observations reported in last 12 hours
    obs_map = get_fresh_observed_prices(db, clean_pin, clean_q, max_age_hours=12)
    for pkey, obs in obs_map.items():
        if float(obs.selling_price or 0) >= 1.0:
            candidates.append(
                {
                    "platform": obs.platform,
                    "selling_price": float(obs.selling_price),
                    "affiliate_url": obs.direct_url or "",
                    "in_stock": True,
                    "is_live_price": True,
                }
            )

    # 2. Direct real-time store fetchers (Blinkit, Flipkart, RapidAPI)
    tasks = []
    if inferred_cat in ("grocery", "electronics", "all"):
        tasks.append(fetch_blinkit_live_items(clean_q, clean_pin, inferred_cat, cfg))
    if not is_food_query(clean_q):
        tasks.append(fetch_flipkart_live_items(clean_q, inferred_cat, cfg))

    unified_rapid_key = resolve_secret("RAPIDAPI_KEY", cfg.rapidapi_key_db)
    if cfg.enable_rapidapi_scraper and unified_rapid_key:
        api_url = (
            cfg.grocery_scraper_url
            if inferred_cat == "grocery"
            else (cfg.fashion_scraper_url if inferred_cat == "fashion" else cfg.ecommerce_scraper_url)
        )
        if api_url:
            tasks.append(fetch_rapidapi_items(api_url, unified_rapid_key, clean_q, clean_pin, inferred_cat, cfg))

    if tasks:
        batches = await asyncio.gather(*tasks, return_exceptions=True)
        for batch in batches:
            if isinstance(batch, list):
                for hit in batch:
                    if isinstance(hit, dict):
                        candidates.append(hit)

    best_by_store: dict[str, dict[str, Any]] = {}
    for c in candidates:
        # Strictly reject out-of-stock / Notify Me or catalog estimates
        if c.get("in_stock") is False:
            continue
        avail_txt = f"{c.get('availability_status') or ''} {c.get('delivery_time') or ''}".lower()
        if any(oos in avail_txt for oos in ("notify", "out of stock", "sold out", "unavailable")):
            continue
        src = str(c.get("source") or "").lower()
        if "catalog" in src or "estimated" in src:
            continue
        try:
            price = float(c.get("selling_price") or 0.0)
        except Exception:
            price = 0.0
        if price < 1.0:
            continue
        plat = str(c.get("platform") or "").strip()
        if not plat:
            continue
        key = plat.lower()
        if key not in best_by_store or price < best_by_store[key]["selling_price"]:
            best_by_store[key] = {
                "platform": plat,
                "selling_price": round(price, 2),
                "affiliate_url": str(c.get("affiliate_url") or ""),
            }
    return best_by_store


async def evaluate_single_cart_price_alert(db, alert: CartPriceAlert, cfg: AppConfig) -> bool:
    """Checks LIVE in-stock store totals for a CartPriceAlert and triggers FCM push ONLY when verified total <= target_price."""
    try:
        raw_items = json.loads(alert.items_json or "[]")
    except Exception:
        raw_items = []
    if not raw_items:
        raw_items = [{"name": alert.alert_title, "qty": 1}]

    clean_pin = alert.pincode if PINCODE_PATTERN.match(str(alert.pincode or "")) else "482001"
    target_names = {"blinkit", "zepto", "flipkart minutes", "bigbasket", "instamart", "amazon", "flipkart", "myntra", "meesho"}
    stores = [
        s
        for s in db.query(MarketplaceStore).filter(MarketplaceStore.is_active == True).order_by(MarketplaceStore.id.asc()).all()
        if s.name.lower() in target_names
    ]
    store_totals: dict[str, dict[str, Any]] = {
        s.name.lower(): {"store": s, "total": 0.0, "matched": 0, "affiliate_url": ""}
        for s in stores
    }

    parsed_entries = [
        (
            str(entry.get("name") or entry.get("query") or alert.alert_title).strip(),
            max(1, int(entry.get("qty") or 1)),
        )
        for entry in raw_items[:25]
    ]
    item_offers_list = await asyncio.gather(
        *(_resolve_live_in_stock_item_offers(db, nm, clean_pin, cfg) for nm, _ in parsed_entries),
        return_exceptions=True,
    )
    for idx, (_nm, qty) in enumerate(parsed_entries):
        live_offers = item_offers_list[idx] if idx < len(item_offers_list) and isinstance(item_offers_list[idx], dict) else {}
        for pkey, offer in live_offers.items():
            bucket = store_totals.get(pkey)
            if not bucket:
                continue
            bucket["total"] = round(bucket["total"] + float(offer["selling_price"]) * qty, 2)
            bucket["matched"] += 1
            if not bucket["affiliate_url"] and offer.get("affiliate_url"):
                bucket["affiliate_url"] = str(offer["affiliate_url"])

    required_matches = len(raw_items[:25])
    # For a cart alert, require all items in stock on that store; for single product require >= 1 live match
    valid_buckets = [
        b for b in store_totals.values()
        if b["matched"] >= (required_matches if required_matches > 1 else 1) and b["total"] > 0
    ]
    if valid_buckets:
        valid_buckets.sort(key=lambda b: (-b["matched"], b["total"]))
        best = valid_buckets[0]
        live_lowest = float(best["total"])
        best_store = best["store"]
        primary_query = str(raw_items[0].get("name") or raw_items[0].get("query") or alert.alert_title)
        direct_url = best["affiliate_url"] or build_store_search_url(best_store, primary_query, clean_pin)
        live_aff_url = wrap_cuelinks_affiliate_url(direct_url, cfg) if "linksredirect.com" not in direct_url else direct_url
        best_plat_name = best_store.name
    else:
        # Never evaluate target drop on unverified catalog estimates or out-of-stock stores
        alert.last_checked_at = datetime.utcnow()
        db.commit()
        return False

    alert.last_checked_price = live_lowest
    alert.last_checked_at = datetime.utcnow()
    if best_plat_name:
        alert.cheapest_platform = best_plat_name
    if live_aff_url:
        alert.affiliate_url = live_aff_url

    if live_lowest > 0 and live_lowest <= float(alert.target_price):
        now_utc = datetime.utcnow()
        claimed = db.execute(
            text(
                "UPDATE cart_price_alerts SET is_triggered = :trig, is_active = :act, triggered_at = :tat "
                "WHERE id = :aid AND is_triggered = :not_trig"
            ),
            {"trig": True, "act": False, "tat": now_utc, "aid": alert.id, "not_trig": False},
        )
        if not claimed.rowcount:
            db.commit()
            return False
        alert.is_triggered = True
        alert.is_active = False
        alert.triggered_at = now_utc
        notif_title = f"🔔 Target Price Hit! ₹{int(round(live_lowest))} on {best_plat_name}"
        notif_body = (
            f"{alert.alert_title} is live & in stock at ₹{int(round(live_lowest))} "
            f"(your target: ₹{int(round(alert.target_price))}). Tap to checkout on {best_plat_name}!"
        )
        # Save in DealNotification feed so in-app & background local notification poller also rings
        deal_notif = DealNotification(
            title=notif_title[:140],
            message=notif_body[:450],
            deep_link_query=alert.alert_title[:140],
            deep_link_url=live_aff_url[:500],
            category="grocery",
        )
        db.add(deal_notif)
        db.commit()

        token_to_use = (alert.fcm_token or "").strip()
        if not token_to_use and alert.device_id:
            dev_tok = db.query(DevicePushToken).filter(DevicePushToken.device_id == alert.device_id).first()
            if dev_tok:
                token_to_use = dev_tok.fcm_token
        await send_high_priority_fcm_price_drop_push(
            fcm_token=token_to_use,
            title=notif_title,
            body=notif_body,
            deep_link_url=live_aff_url,
            search_query=alert.alert_title,
            alert_id=alert.id,
        )
        return True

    db.commit()
    return False


async def scan_and_notify_verified_live_deals(db: Any, cfg: AppConfig) -> int:
    """Finds genuinely verified live price drops & active Cuelinks offers and broadcasts deduplicated FCM pushes."""
    now_ts = time.time()
    # Prune expired in-memory dedupe entries older than 24h
    for k in [k for k, ts in _NOTIFIED_DEAL_KEYS.items() if now_ts - ts > 86400]:
        _NOTIFIED_DEAL_KEYS.pop(k, None)

    recent_cutoff = datetime.utcnow() - timedelta(hours=24)
    recent_titles = {
        (row.title or "").strip().lower()
        for row in db.query(DealNotification)
        .filter(DealNotification.created_at >= recent_cutoff)
        .limit(120)
        .all()
    }

    payload = await get_verified_live_deals_and_coupons(
        db,
        cfg,
        pincode="482001",
        limit=25,
        force_refresh=True,
    )
    deals = payload.get("deals") or []
    sent_count = 0

    for d in deals:
        if sent_count >= 2:
            break
        deal_type = str(d.get("deal_type") or "")
        store = str(d.get("store") or "")
        title = str(d.get("title") or "").strip()
        aff_url = str(d.get("affiliate_url") or "").strip()
        if not store or not title or not is_safe_http_url(aff_url):
            continue
        if d.get("in_stock") is not True or d.get("verified") is not True:
            continue

        if deal_type == "price_drop":
            pct = float(d.get("discount_pct") or 0.0)
            sav = float(d.get("savings") or 0.0)
            sell = float(d.get("selling_price") or 0.0)
            mrp = float(d.get("mrp") or 0.0)
            if pct < 10.0 or sav < 5.0 or sell <= 0 or mrp <= sell:
                continue
            notif_title = f"🔥 {int(round(pct))}% OFF Live Drop on {store}: ₹{int(round(sell))}"
            notif_body = f"{title} dropped to ₹{int(round(sell))} (MRP ₹{int(round(mrp))}, Save ₹{int(round(sav))}) · In Stock now!"
        else:
            # Verified active Cuelinks coupon or offer
            code = str(d.get("coupon_code") or d.get("code") or "").strip().upper()
            desc = str(d.get("description") or "").strip()
            notif_title = f"🏷️ Verified {store} Deal" + (f": Code {code}" if code else " Live")
            notif_body = f"{title}" + (f" · {desc}" if desc and desc != title else "")

        deal_key = str(d.get("deal_id") or notif_title).strip().lower()
        if deal_key in _NOTIFIED_DEAL_KEYS or notif_title.strip().lower() in recent_titles:
            continue

        notif_row = DealNotification(
            title=notif_title[:140],
            message=notif_body[:450],
            deep_link_query=str(d.get("deep_link_query") or title)[:140],
            deep_link_url=aff_url[:500],
            category=str(d.get("category") or "all")[:30],
        )
        db.add(notif_row)
        db.commit()
        recent_titles.add(notif_title.strip().lower())
        _NOTIFIED_DEAL_KEYS[deal_key] = now_ts

        await send_fcm_topic_verified_deal_push(
            title=notif_title[:120],
            body=notif_body[:350],
            data_payload={
                "type": "verified_deal",
                "deal_type": deal_type,
                "store": store,
                "deep_link_url": aff_url,
                "deep_link_query": str(d.get("deep_link_query") or title)[:120],
                "coupon_code": str(d.get("coupon_code") or d.get("code") or ""),
            },
            tag=deal_key,
            cfg=cfg,
        )
        sent_count += 1

    return sent_count


async def run_cart_price_alerts_check_cycle() -> int:
    db = SessionLocal()
    triggered_count = 0
    try:
        cfg = db.query(AppConfig).first()
        if not cfg:
            return 0
        # Also sync latest GitHub release in background every 30-min cycle
        auto_sync = True if getattr(cfg, "auto_sync_github_releases", None) is None else bool(cfg.auto_sync_github_releases)
        if auto_sync:
            gh = await fetch_latest_github_release_info(force=False)
            if gh and parse_semver_tuple(gh["version"]) > parse_semver_tuple(cfg.latest_app_version or "2.0.0"):
                cfg.latest_app_version = gh["version"]
                cfg.apk_download_url = gh["client_apk_url"]
                cfg.admin_apk_download_url = gh["admin_apk_url"]
                if gh.get("release_notes"):
                    cfg.update_message = gh["release_notes"][:300]
                db.commit()
                await announce_app_update_if_new(
                    db,
                    cfg,
                    cfg.latest_app_version,
                    cfg.update_message or "",
                    cfg.apk_download_url or DEFAULT_CLIENT_APK_URL,
                )
        active_alerts = (
            db.query(CartPriceAlert)
            .filter(CartPriceAlert.is_active == True, CartPriceAlert.is_triggered == False)
            .limit(200)
            .all()
        )
        for alert in active_alerts:
            fired = await evaluate_single_cart_price_alert(db, alert, cfg)
            if fired:
                triggered_count += 1

        deals_pushed = await scan_and_notify_verified_live_deals(db, cfg)
        triggered_count += deals_pushed
        return triggered_count
    except Exception:
        return triggered_count
    finally:
        db.close()


async def cart_price_alerts_scheduler_loop() -> None:
    """30-minute background scheduler checking live store totals for all active cart/product price alerts."""
    await asyncio.sleep(10)
    while True:
        try:
            await run_cart_price_alerts_check_cycle()
        except Exception:
            pass
        await asyncio.sleep(1800)  # 30 minutes


async def render_keepalive_self_ping_loop() -> None:
    """Pings RENDER_EXTERNAL_URL/ping every 9 minutes so Render free-tier instances stay awake."""
    await asyncio.sleep(45)
    lock_path = "/tmp/jhatpat_self_ping.pid"
    while True:
        try:
            should_ping = True
            try:
                pid_now = str(os.getpid())
                if os.path.exists(lock_path) and (time.time() - os.path.getmtime(lock_path)) < 600:
                    with open(lock_path, "r", encoding="utf-8") as lf:
                        owner = lf.read().strip()
                    if owner and owner != pid_now:
                        should_ping = False
                if should_ping:
                    with open(lock_path, "w", encoding="utf-8") as lf:
                        lf.write(pid_now)
            except Exception:
                should_ping = True

            if should_ping:
                base_url = (
                    os.getenv("RENDER_EXTERNAL_URL", "").strip()
                    or os.getenv("PUBLIC_BASE_URL", "").strip()
                    or "https://jhatpatcompare.onrender.com"
                ).rstrip("/")
                if base_url.startswith(("http://", "https://")):
                    async with httpx.AsyncClient(timeout=10.0, follow_redirects=True) as client:
                        await client.get(f"{base_url}/ping")
        except Exception:
            pass
        await asyncio.sleep(540)  # 9 minutes


@app.on_event("startup")
async def start_background_price_alert_scheduler() -> None:
    asyncio.create_task(cart_price_alerts_scheduler_loop())
    asyncio.create_task(render_keepalive_self_ping_loop())


@app.post("/api/alerts/cart")
async def create_cart_price_alert(request: Request):
    body = await request.json()
    raw_device = str(body.get("device_id") or "").strip()
    device_id = raw_device if DEVICE_ID_PATTERN.match(raw_device) else "GUEST_ALERT_USER"
    fcm_token = str(body.get("fcm_token") or "").strip()[:512]
    raw_pin = str(body.get("pincode") or "482001").strip()
    pincode = raw_pin if PINCODE_PATTERN.match(raw_pin) else "482001"
    alert_type = "product" if str(body.get("alert_type") or "").lower() == "product" else "cart"
    alert_title = str(body.get("alert_title") or body.get("title") or "Smart Grocery Basket").strip()[:180]
    try:
        current_price = max(1.0, float(body.get("current_price") or 0))
        target_price = max(1.0, float(body.get("target_price") or 0))
    except Exception:
        raise HTTPException(status_code=400, detail="Please enter a valid Target Price in ₹.")

    cheapest_platform = str(body.get("cheapest_platform") or "Blinkit").strip()[:60]
    raw_aff_url = str(body.get("affiliate_url") or "").strip()[:500]
    raw_items = body.get("items") if isinstance(body.get("items"), list) else []
    cleaned_items: list[dict[str, Any]] = []
    for it in raw_items[:25]:
        if isinstance(it, dict):
            nm = str(it.get("name") or it.get("query") or "").strip()[:120]
            qt = max(1, min(20, int(it.get("qty") or 1)))
            if nm:
                cleaned_items.append({"name": nm, "qty": qt})
        elif isinstance(it, str) and it.strip():
            cleaned_items.append({"name": it.strip()[:120], "qty": 1})
    if not cleaned_items:
        cleaned_items = [{"name": alert_title, "qty": 1}]

    db = SessionLocal()
    try:
        authed = resolve_authenticated_user_py(request, db)
        if authed and DEVICE_ID_PATTERN.match(authed.device_id or ""):
            device_id = authed.device_id
        cfg = db.query(AppConfig).first()
        if fcm_token and DEVICE_ID_PATTERN.match(device_id):
            existing_tok = db.query(DevicePushToken).filter(DevicePushToken.device_id == device_id).first()
            if existing_tok:
                existing_tok.fcm_token = fcm_token
                existing_tok.updated_at = datetime.utcnow()
            else:
                db.add(DevicePushToken(device_id=device_id, fcm_token=fcm_token, platform="android"))
            db.commit()

        if not raw_aff_url or not is_safe_http_url(raw_aff_url):
            store_obj = (
                db.query(MarketplaceStore)
                .filter(MarketplaceStore.name.ilike(cheapest_platform))
                .first()
                or db.query(MarketplaceStore).filter(MarketplaceStore.is_active == True).first()
            )
            if store_obj and cfg:
                direct_u = build_store_search_url(store_obj, cleaned_items[0]["name"], pincode)
                raw_aff_url = wrap_cuelinks_affiliate_url(direct_u, cfg)

        alert = CartPriceAlert(
            device_id=device_id,
            fcm_token=fcm_token,
            pincode=pincode,
            alert_type=alert_type,
            alert_title=alert_title,
            items_json=json.dumps(cleaned_items),
            current_price=current_price,
            target_price=target_price,
            last_checked_price=current_price,
            cheapest_platform=cheapest_platform,
            affiliate_url=raw_aff_url,
            is_active=True,
            is_triggered=False,
        )
        db.add(alert)
        db.commit()
        db.refresh(alert)

        triggered_now = False
        if cfg and current_price <= target_price:
            triggered_now = await evaluate_single_cart_price_alert(db, alert, cfg)
            db.refresh(alert)

        return {
            "status": "created",
            "triggered_immediately": triggered_now,
            "check_interval_minutes": 30,
            "alert": format_cart_price_alert_row(alert),
            "message": (
                f"🔔 Target Price ₹{int(round(target_price))} already reached on {alert.cheapest_platform}! Push alert sent."
                if triggered_now
                else f"🔔 Price Alert set for ₹{int(round(target_price))}! We will check live store prices every 30 mins and send a push notification as soon as it drops."
            ),
        }
    finally:
        db.close()


@app.get("/api/alerts/cart")
def list_cart_price_alerts(request: Request, device_id: str = ""):
    db = SessionLocal()
    try:
        authed = resolve_authenticated_user_py(request, db)
        effective_dev = authed.device_id if authed else device_id.strip()
        if not DEVICE_ID_PATTERN.match(effective_dev):
            return {"check_interval_minutes": 30, "alerts": []}
        rows = (
            db.query(CartPriceAlert)
            .filter(CartPriceAlert.device_id == effective_dev)
            .order_by(CartPriceAlert.id.desc())
            .limit(30)
            .all()
        )
        return {
            "check_interval_minutes": 30,
            "alerts": [format_cart_price_alert_row(r) for r in rows],
        }
    finally:
        db.close()


@app.delete("/api/alerts/cart/{alert_id}")
def delete_cart_price_alert(alert_id: int, request: Request, device_id: str = ""):
    db = SessionLocal()
    try:
        authed = resolve_authenticated_user_py(request, db)
        effective_dev = authed.device_id if authed else device_id.strip()
        if not DEVICE_ID_PATTERN.match(effective_dev):
            raise HTTPException(status_code=400, detail="Valid device_id or user session is required.")
        row = (
            db.query(CartPriceAlert)
            .filter(CartPriceAlert.id == alert_id, CartPriceAlert.device_id == effective_dev)
            .first()
        )
        if not row:
            raise HTTPException(status_code=404, detail="Price alert not found.")
        db.delete(row)
        db.commit()
        return {"status": "deleted", "id": alert_id}
    finally:
        db.close()


@app.post("/api/alerts/cart/check-now")
async def force_check_cart_price_alerts(_admin: str = Depends(verify_admin)):
    triggered = await run_cart_price_alerts_check_cycle()
    return {"status": "checked", "triggered_count": triggered}


# ---------------------------------------------------------------------------
# FEATURE 3: APP STORE READINESS — PUBLIC PRIVACY POLICY PAGE (GET /privacy)
# Ready for Indus Appstore, Amazon Appstore, Samsung Galaxy Store & Google Play
# ---------------------------------------------------------------------------
PRIVACY_POLICY_HTML = """<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Privacy Policy — JhatpatCompare (India's Real-Time Price Comparison SuperApp)</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
    body { background: #F4F7FA; color: #0F172A; line-height: 1.65; padding-bottom: 60px; }
    header { background: linear-gradient(135deg, #06152D 0%, #0A1E3D 100%); color: #fff; padding: 36px 20px; text-align: center; border-bottom: 3px solid #F7C948; }
    header h1 { font-size: 26px; font-weight: 900; letter-spacing: 0.4px; margin-bottom: 8px; }
    header p { color: #F7C948; font-size: 13px; font-weight: 700; }
    .container { max-width: 840px; margin: 28px auto; padding: 0 18px; }
    .card { background: #fff; border-radius: 20px; padding: 28px; box-shadow: 0 8px 28px rgba(10,30,61,0.06); border: 1px solid #E2E8F0; }
    h2 { font-size: 18px; font-weight: 800; color: #0A1E3D; margin: 24px 0 8px; padding-bottom: 6px; border-bottom: 1px solid #F1F5F9; }
    h2:first-of-type { margin-top: 0; }
    p, li { font-size: 14px; color: #334155; margin-bottom: 10px; }
    ul { padding-left: 20px; margin-bottom: 14px; }
    .badge { display: inline-block; background: #ECFDF5; color: #047857; border: 1px solid #6EE7B7; font-size: 12px; font-weight: 800; padding: 4px 12px; border-radius: 999px; margin-bottom: 16px; }
    .footer { text-align: center; margin-top: 24px; font-size: 12px; color: #64748B; }
    a { color: #047857; font-weight: 700; text-decoration: none; }
  </style>
</head>
<body>
  <header>
    <h1>⚡ JhatpatCompare — Privacy Policy</h1>
    <p>Effective Date: November 30, 2026 • Package ID: com.jhatpatcompare.jhatpat_compare</p>
  </header>
  <div class="container">
    <div class="card">
      <span class="badge">✓ Verified Compliant: Indus Appstore • Amazon Appstore • Samsung Galaxy Store • Google Play</span>
      <h2>1. Overview</h2>
      <p>
        JhatpatCompare ("we", "our", or "the App") is a real-time price comparison and smart shopping assistant for Indian consumers,
        enabling users to compare live prices across Blinkit, Zepto, BigBasket, Flipkart Minutes, Instamart, Amazon, Flipkart, Myntra, Meesho, Swiggy, and Zomato.
        We respect your privacy and are committed to protecting it in compliance with the Digital Personal Data Protection Act, 2023 (India) and global app store standards.
      </p>

      <h2>2. Information We Collect & Why</h2>
      <ul>
        <li><strong>Delivery Pincode & Approximate Location (Optional):</strong> Used solely to display accurate hyperlocal quick-commerce prices and delivery ETAs for your area. You may enter any 6-digit pincode manually without granting GPS permission.</li>
        <li><strong>Camera & Photo Gallery (Optional):</strong> Used only when you actively tap the Barcode Scanner or AI Grocery List Scanner to read product barcodes or handwritten shopping lists. Images are processed transiently and are never sold or shared.</li>
        <li><strong>Microphone / Voice Input (Optional):</strong> Used only when you tap the Voice Search microphone icon to convert your spoken product query into text.</li>
        <li><strong>Push Notification Token (Firebase Cloud Messaging):</strong> Used to deliver your requested Target Cart & Product Price Drop Bell Alerts and opted-in daily deal broadcasts.</li>
        <li><strong>Optional Cloud Wallet Account:</strong> You can use JhatpatCompare with zero login. If you choose to sync your wallet across devices, we store your name, 10-digit mobile number (or Google email), and encrypted password hash.</li>
      </ul>

      <h2>3. Affiliate Links & Third-Party Stores</h2>
      <p>
        When you tap "Buy Now" or "Compare & Checkout", JhatpatCompare directs you to the official merchant page (such as Blinkit, Zepto, Amazon, Flipkart, BigBasket, Myntra, or Meesho) via verified affiliate networks (including Cuelinks). All purchases, payments, and order deliveries happen directly on the respective store platform under their privacy policy.
      </p>

      <h2>4. Advertising & Analytics (Google AdMob)</h2>
      <p>
        The app displays non-intrusive advertisements served by Google AdMob to keep JhatpatCompare free for all users and to fund user wallet rewards. Google AdMob may use your device's advertising ID in accordance with Google's Privacy & Terms (<a href="https://policies.google.com/technologies/ads" target="_blank" rel="noopener">policies.google.com/technologies/ads</a>).
      </p>

      <h2>5. Data Security, Retention & Account Deletion</h2>
      <p>
        All communication between the JhatpatCompare app and our servers (`jhatpatcompare.onrender.com`) is encrypted via HTTPS/TLS. We never sell your personal data to third parties. You can clear your local wishlist, price alerts, or sign out of your cloud wallet at any time from the Profile tab, or request complete account deletion by contacting us below.
      </p>

      <h2>6. Contact & Grievance Officer</h2>
      <p>
        For any privacy questions, data deletion requests, or support inquiries, please contact:<br/>
        <strong>JhatpatCompare Support Team</strong><br/>
        Email: <a href="mailto:akashtyagi534@gmail.com">akashtyagi534@gmail.com</a><br/>
        Website: <a href="https://jhatpatcompare.onrender.com">https://jhatpatcompare.onrender.com</a>
      </p>
    </div>
    <div class="footer">
      © 2026 JhatpatCompare. Built for Smart Indian Shoppers.
    </div>
  </div>
</body>
</html>
"""


TERMS_OF_SERVICE_HTML = """<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <meta name="robots" content="index, follow" />
  <meta name="description" content="Terms of Service for JhatpatCompare — Live price comparison across Blinkit, Zepto, Flipkart Minutes, BigBasket, Amazon, Flipkart, Myntra & Meesho." />
  <link rel="canonical" href="https://jhatpatcompare.onrender.com/terms" />
  <title>Terms of Service — JhatpatCompare</title>
  <style>
    * { box-sizing: border-box; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
    body { margin: 0; background: #F4F7FA; color: #0F172A; line-height: 1.65; }
    .wrap { max-width: 820px; margin: 32px auto; padding: 0 18px; }
    .card { background: #fff; border-radius: 18px; padding: 28px; box-shadow: 0 10px 28px rgba(10,30,61,0.08); border: 1px solid #E2E8F0; }
    h1 { color: #0A1E3D; margin-top: 0; font-size: 26px; }
    h2 { color: #0A1E3D; margin-top: 24px; font-size: 18px; border-left: 4px solid #F7C948; padding-left: 10px; }
    p, li { color: #334155; font-size: 14.5px; }
    .meta { display: inline-block; background: #FFF8DC; color: #8A5A00; padding: 4px 12px; border-radius: 999px; font-size: 12px; font-weight: 700; margin-bottom: 14px; }
    a { color: #1D4ED8; }
    .nav { margin-bottom: 16px; font-size: 13px; }
  </style>
</head>
<body>
  <div class="wrap">
    <div class="nav"><a href="/">← Back to JhatpatCompare Home</a> · <a href="/privacy-policy">Privacy Policy</a></div>
    <div class="card">
      <span class="meta">Effective Date: April 2026</span>
      <h1>Terms of Service — JhatpatCompare</h1>
      <p>
        By downloading, installing, or using JhatpatCompare (the Android app or website at <strong>jhatpatcompare.onrender.com</strong>), you agree to these Terms of Service.
      </p>

      <h2>1. Live Price Comparison &amp; Accuracy</h2>
      <p>
        JhatpatCompare aggregates real-time prices, delivery ETAs, stock availability, and verified promotional coupons across supported marketplaces including Blinkit, Zepto, Flipkart Minutes, BigBasket, Swiggy Instamart, Amazon, Flipkart, Myntra, and Meesho. Final item prices, taxes, delivery fees, and surge charges are confirmed directly on the merchant's app or website at checkout.
      </p>

      <h2>2. Third-Party Merchants &amp; Affiliate Links</h2>
      <p>
        Purchases take place directly between you and the respective store. Outgoing store links may use verified affiliate tracking (including Cuelinks) at no additional cost to you. JhatpatCompare is not responsible for merchant order fulfillment, refunds, or store policy changes.
      </p>

      <h2>3. Cashback Wallet, Vouchers &amp; Referrals</h2>
      <p>
        Promotional rewards, ad-share credits, referral bonuses, and gift vouchers are subject to anti-fraud verification and minimum withdrawal rules configured within the app. Automated abuse, fake accounts, or script tampering will result in reward forfeiture.
      </p>

      <h2>4. Service Availability</h2>
      <p>
        We may temporarily display a scheduled maintenance notice while upgrading servers or pricing APIs. We reserve the right to update features, supported stores, and these terms at any time.
      </p>

      <h2>5. Contact Support</h2>
      <p>
        Questions regarding these terms can be sent to <a href="mailto:akashtyagi534@gmail.com">akashtyagi534@gmail.com</a>.
      </p>
    </div>
  </div>
</body>
</html>
"""


@app.get("/privacy", response_class=HTMLResponse)
def public_privacy_policy_page():
    return HTMLResponse(content=PRIVACY_POLICY_HTML)


@app.get("/privacy-policy", response_class=HTMLResponse)
def public_privacy_policy_slug_page():
    return HTMLResponse(content=PRIVACY_POLICY_HTML)


@app.get("/api/privacy", response_class=HTMLResponse)
def api_public_privacy_policy_page():
    return HTMLResponse(content=PRIVACY_POLICY_HTML)


@app.get("/terms", response_class=HTMLResponse)
def public_terms_of_service_page():
    return HTMLResponse(content=TERMS_OF_SERVICE_HTML)


@app.get("/robots.txt", response_class=PlainTextResponse)
def public_robots_txt():
    return PlainTextResponse(
        content=(
            "User-agent: *\n"
            "Allow: /\n"
            "Allow: /privacy-policy\n"
            "Allow: /terms\n"
            "Disallow: /admin\n"
            "Disallow: /api/admin\n"
            "Sitemap: https://jhatpatcompare.onrender.com/sitemap.xml\n"
        )
    )


@app.get("/sitemap.xml")
def public_sitemap_xml():
    xml_body = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
        '  <url><loc>https://jhatpatcompare.onrender.com/</loc><changefreq>weekly</changefreq><priority>1.0</priority></url>\n'
        '  <url><loc>https://jhatpatcompare.onrender.com/privacy-policy</loc><changefreq>monthly</changefreq><priority>0.6</priority></url>\n'
        '  <url><loc>https://jhatpatcompare.onrender.com/terms</loc><changefreq>monthly</changefreq><priority>0.6</priority></url>\n'
        '</urlset>'
    )
    return Response(content=xml_body, media_type="application/xml")


@app.get("/", response_class=HTMLResponse)
def public_landing_page():
    db = SessionLocal()
    try:
        cfg = db.query(AppConfig).first()
        ver = html.escape((cfg.latest_app_version or "2.0.0").strip()) if cfg else "2.0.0"
        raw_client_apk = (getattr(cfg, "apk_download_url", None) or DEFAULT_CLIENT_APK_URL).strip() if cfg else DEFAULT_CLIENT_APK_URL
        if not is_safe_http_url(raw_client_apk) or "jhatpatcompare-client-arm64.apk" not in raw_client_apk.lower():
            raw_client_apk = DEFAULT_CLIENT_APK_URL
        client_apk_href = html.escape(raw_client_apk)
        msg = html.escape(
            (
                (cfg.update_message or "") if cfg else ""
            ).strip()
            or "Compare live prices across Blinkit, Zepto, Flipkart Minutes, BigBasket, Instamart, Amazon, Flipkart, Myntra & Meesho in seconds."
        )
        schema_json = json.dumps(
            {
                "@context": "https://schema.org",
                "@type": "MobileApplication",
                "name": "JhatpatCompare",
                "operatingSystem": "Android",
                "applicationCategory": "ShoppingApplication",
                "softwareVersion": ver,
                "url": "https://jhatpatcompare.onrender.com/",
                "downloadUrl": raw_client_apk,
                "offers": {"@type": "Offer", "price": "0", "priceCurrency": "INR"},
                "description": "Compare real-time grocery, quick-commerce, electronics, fashion, and food delivery prices across India's top shopping apps.",
            }
        )
        return HTMLResponse(
            content=f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <meta name="robots" content="index, follow" />
  <meta name="description" content="JhatpatCompare — Compare live prices &amp; stock across Blinkit, Zepto, Flipkart Minutes, BigBasket, Instamart, Amazon, Flipkart, Myntra &amp; Meesho. Download the latest Android APK." />
  <meta name="keywords" content="JhatpatCompare, grocery price comparison India, Blinkit vs Zepto, compare prices Android app, instant delivery price tracker" />
  <link rel="canonical" href="https://jhatpatcompare.onrender.com/" />
  <meta property="og:title" content="JhatpatCompare — India's Fastest Smart Price Comparison App" />
  <meta property="og:description" content="Find the lowest real-time prices across 9 top Indian grocery, quick-commerce, fashion &amp; shopping apps." />
  <meta property="og:type" content="website" />
  <meta property="og:url" content="https://jhatpatcompare.onrender.com/" />
  <meta name="twitter:card" content="summary" />
  <meta name="twitter:title" content="JhatpatCompare — Smart Live Price Comparison App" />
  <meta name="twitter:description" content="Download JhatpatCompare v{ver} APK to compare prices live across Blinkit, Zepto, Amazon, Flipkart &amp; more." />
  <title>JhatpatCompare — India's Fastest Smart Price Comparison App (Download APK)</title>
  <script type="application/ld+json">{schema_json}</script>
  <style>
    * {{ box-sizing: border-box; margin: 0; padding: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }}
    body {{ background: #F4F7FA; color: #0F172A; line-height: 1.55; }}
    .page {{ max-width: 860px; margin: 0 auto; padding: 28px 18px 48px; }}
    .card {{ background: #fff; border-radius: 24px; padding: 28px; box-shadow: 0 14px 40px rgba(10,30,61,0.10); border: 1px solid #E2E8F0; }}
    .hero {{ background: linear-gradient(135deg, #0A1E3D 0%, #102D5A 100%); color: #fff; border-radius: 18px; padding: 28px 22px; text-align: center; margin-bottom: 22px; }}
    .badge {{ display: inline-block; background: rgba(247,201,72,0.18); color: #F7C948; border: 1px solid rgba(247,201,72,0.45); font-size: 12px; font-weight: 800; padding: 5px 12px; border-radius: 999px; margin-bottom: 12px; }}
    h1 {{ font-size: 30px; font-weight: 900; color: #FFFFFF; margin-bottom: 10px; letter-spacing: -0.4px; }}
    h1 span {{ color: #F7C948; }}
    .hero p {{ font-size: 15px; color: #E2E8F0; max-width: 620px; margin: 0 auto 20px; }}
    .btn-primary {{ display: inline-block; background: #F7C948; color: #0A1E3D; text-decoration: none; padding: 15px 26px; border-radius: 14px; font-weight: 900; font-size: 16px; box-shadow: 0 6px 16px rgba(247,201,72,0.35); }}
    .btn-primary:hover {{ background: #FDE047; }}
    .stores {{ display: flex; flex-wrap: wrap; gap: 8px; justify-content: center; margin-top: 18px; }}
    .store-pill {{ background: rgba(255,255,255,0.12); color: #F8FAFC; padding: 4px 11px; border-radius: 999px; font-size: 12px; font-weight: 600; }}
    .features {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(210px, 1fr)); gap: 14px; margin: 22px 0; }}
    .feat {{ background: #F8FAFC; border: 1px solid #E2E8F0; border-radius: 14px; padding: 16px; }}
    .feat h2 {{ font-size: 15px; color: #0A1E3D; margin-bottom: 6px; }}
    .feat p {{ font-size: 13px; color: #475569; }}
    .note {{ font-size: 13px; color: #475569; text-align: center; margin-bottom: 16px; }}
    footer {{ text-align: center; margin-top: 20px; padding-top: 16px; border-top: 1px solid #E2E8F0; font-size: 13px; color: #64748B; }}
    footer a {{ color: #0A1E3D; font-weight: 700; text-decoration: none; margin: 0 10px; }}
    footer a:hover {{ text-decoration: underline; }}
  </style>
</head>
<body>
  <main class="page">
    <section class="card">
      <div class="hero">
        <span class="badge">⚡ Official 64-bit Android Release · v{ver}</span>
        <h1>Jhatpat<span>Compare</span> ⚡</h1>
        <p>{msg}</p>
        <a class="btn-primary" href="{client_apk_href}" rel="noopener">Download Android App (Latest APK)</a>
        <div class="stores" aria-label="Supported Indian stores">
          <span class="store-pill">Blinkit</span>
          <span class="store-pill">Zepto</span>
          <span class="store-pill">Flipkart Minutes</span>
          <span class="store-pill">BigBasket</span>
          <span class="store-pill">Instamart</span>
          <span class="store-pill">Amazon</span>
          <span class="store-pill">Flipkart</span>
          <span class="store-pill">Myntra</span>
          <span class="store-pill">Meesho</span>
        </div>
      </div>

      <div class="features">
        <article class="feat">
          <h2>⚡ Real-Time Price Check</h2>
          <p>Compare exact pack prices, stock status, and delivery times by pincode before you place an order.</p>
        </article>
        <article class="feat">
          <h2>🔔 Live Price Drop Alerts</h2>
          <p>Track groceries or shopping baskets and get instant push alerts whenever your target price drops.</p>
        </article>
        <article class="feat">
          <h2>🎟️ Verified Live Coupons</h2>
          <p>Browse active daily store coupons and genuine price drops without fake promo clutter.</p>
        </article>
      </div>

      <p class="note">
        Direct signed GitHub Release download: <code>JhatpatCompare-Client-arm64.apk</code> (v{ver}). Support: <a href="mailto:akashtyagi534@gmail.com">akashtyagi534@gmail.com</a>
      </p>

      <footer>
        <a href="/privacy-policy">Privacy Policy</a> ·
        <a href="/terms">Terms of Service</a> ·
        <a href="/api/app/download?app_mode=admin">Admin APK</a>
      </footer>
    </section>
  </main>
</body>
</html>"""
        )
    finally:
        db.close()


