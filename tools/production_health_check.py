#!/usr/bin/env python3
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import sys
import time
import urllib.error
import urllib.request
from urllib.parse import urlsplit


def fetch(url, headers=None, timeout=20):
    request = urllib.request.Request(url, headers=headers or {})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        body = response.read()
        return response.status, dict(response.headers.items()), body


def check(name, url, headers=None, marker=None, absent_marker=None, allowed_statuses=(200,), retries=3, delay=10):
    last_error = None
    for attempt in range(1, retries + 1):
        try:
            status, _, body = fetch(url, headers)
            if status not in allowed_statuses:
                raise RuntimeError(f"HTTP {status}")
            if marker:
                text = body.decode("utf-8", errors="replace")
                if marker not in text:
                    raise RuntimeError(f"Expected marker not found: {marker}")
            if absent_marker:
                text = body.decode("utf-8", errors="replace")
                if absent_marker in text:
                    raise RuntimeError(f"Forbidden marker still present: {absent_marker}")
            return {"name": name, "url": url, "status": "ok", "http_status": status}
        except urllib.error.HTTPError as error:
            if error.code in allowed_statuses:
                return {"name": name, "url": url, "status": "ok", "http_status": error.code}
            last_error = str(error)
            if attempt < retries:
                time.sleep(delay)
        except (urllib.error.URLError, TimeoutError, RuntimeError) as error:
            last_error = str(error)
            if attempt < retries:
                time.sleep(delay)
    return {"name": name, "url": url, "status": "failed", "error": last_error}


def check_preflight(name, url, origin, retries=3, delay=5):
    last_error = None
    for attempt in range(1, retries + 1):
        try:
            request = urllib.request.Request(
                url,
                data=b"",
                method="OPTIONS",
                headers={
                    "Origin": origin,
                    "Access-Control-Request-Method": "POST",
                    "Access-Control-Request-Headers": "authorization, apikey, content-type",
                },
            )
            with urllib.request.urlopen(request, timeout=20) as response:
                allowed_origin = response.headers.get("Access-Control-Allow-Origin", "")
                allowed_methods = response.headers.get("Access-Control-Allow-Methods", "")
                if allowed_origin != origin:
                    raise RuntimeError(f"Unexpected Access-Control-Allow-Origin: {allowed_origin or '(missing)'}")
                if "POST" not in allowed_methods:
                    raise RuntimeError(f"POST is not allowed by CORS: {allowed_methods or '(missing)'}")
                return {"name": name, "url": url, "status": "ok", "http_status": response.status}
        except (urllib.error.URLError, TimeoutError, RuntimeError) as error:
            last_error = str(error)
            if attempt < retries:
                time.sleep(delay)
    return {"name": name, "url": url, "status": "failed", "error": last_error}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--frontend", default="https://payruxa.com/")
    parser.add_argument("--supabase", default="https://pihesnxftmrzmsoikvfz.supabase.co")
    parser.add_argument("--publishable-key", default="sb_publishable_r14npkqDg7b8nthhvljX3A_HugjXL1S")
    args = parser.parse_args()

    headers = {"apikey": args.publishable_key, "Accept": "application/json"}
    frontend_origin = f"{urlsplit(args.frontend).scheme}://{urlsplit(args.frontend).netloc}"
    checks = [
        lambda: check("member frontend", args.frontend + "index.html", marker="<html", retries=5),
        lambda: check("canonical social metadata uses custom domain", args.frontend + "index.html", marker='<meta property="og:url" content="https://payruxa.com/">', absent_marker="https://world-inc-dev.github.io/Payruxa/", retries=5),
        lambda: check_preflight("registration availability CORS", args.supabase + "/functions/v1/signup-availability", origin=frontend_origin),
        lambda: check_preflight("activation checkout CORS", args.supabase + "/functions/v1/activation-checkout", origin=frontend_origin),
        lambda: check_preflight("wallet top-up CORS", args.supabase + "/functions/v1/wallet-topup", origin=frontend_origin),
        lambda: check_preflight("withdrawal payout CORS", args.supabase + "/functions/v1/withdrawal-payout", origin=frontend_origin),
        lambda: check_preflight("Marketplace checkout CORS", args.supabase + "/functions/v1/marketplace-checkout", origin=frontend_origin),
        lambda: check_preflight("Marketplace fulfilment CORS", args.supabase + "/functions/v1/marketplace-fulfilment", origin=frontend_origin),
        lambda: check_preflight("launch notification signup CORS", args.supabase + "/functions/v1/launch-notify-signup", origin=frontend_origin),
        lambda: check("public landing uses verified-session visibility", args.frontend + "index.html", marker="function showPublicLanding(){", absent_marker="payruxa-returning-session-hint", retries=5),
        lambda: check("public landing starts hidden until auth resolves", args.frontend + "index.html", marker='<div class="public-landing" id="publicLanding" hidden>', retries=5),
        lambda: check("public landing restores green hero panel", args.frontend + "payruxa-platform.css?v=20261226-28", marker="payruxa-public-landing-green-hero-v1", retries=5),
        lambda: check("public landing keeps member shell hidden until authentication", args.frontend + "payruxa-platform.css?v=20261226-28", marker="html.genz-app-shell-hidden #sidebar", retries=5),
        lambda: check("public landing hides shell during initial boot", args.frontend + "payruxa-platform.css?v=20261226-28", marker="payruxa-public-shell-boot-guard-v1", retries=5),
        lambda: check("public landing includes conversion tagline reveal", args.frontend + "index.html", marker="payruxa-tagline-reveal", retries=5),
        lambda: check("public landing has no extra explore section", args.frontend + "index.html", marker="Discover the Payruxa Marketplace.", absent_marker="More ways to take part.", retries=5),
        lambda: check("community activity opens signup", args.frontend + "index.html", marker="Create an account to see live members", absent_marker="Sign in to see live members", retries=5),
        lambda: check("public landing isolates dashboard chrome", args.frontend + "payruxa-platform.css?v=20261226-28", marker="payruxa-public-shell-isolation-and-background-v1", retries=5),
        lambda: check("public landing hides dashboard sidebar when visible", args.frontend + "payruxa-platform.css?v=20261226-28", marker="html:has(#publicLanding:not([hidden])) #sidebar", retries=5),
        lambda: check("service worker refreshes navigation from network", args.frontend + "sw.js", marker="Always revalidate document navigations first.", retries=5),
        lambda: check("marketplace uses admin-curated empty state", args.frontend + "index.html", marker="Products and services will appear here as they are added through the Payruxa admin dashboard.", absent_marker="FOR SHOPPERS", retries=5),
        lambda: check("landing page removes old how-it-works section and disclosure", args.frontend + "index.html", marker="Create your account, activate it, and get started.", absent_marker="Illustrative examples, not customer testimonials.", retries=5),
        lambda: check("rank contrast override", args.frontend + "payruxa-platform.css?v=20261226-28", marker="payruxa-rank-solid-readable-v1", retries=5),
        lambda: check("final readable text and referral layout overrides", args.frontend + "payruxa-platform.css?v=20261226-28", marker="payruxa-final-readable-text-and-referral-fit-v1", retries=5),
        lambda: check("referral history has contained horizontal scrolling", args.frontend + "payruxa-platform.css?v=20261226-28", marker="#referralCommissionHistory", retries=5),
        lambda: check("referral page does not clip its outer content", args.frontend + "payruxa-platform.css?v=20261226-28", marker="html body #dashboard #referrals {", absent_marker="html body #dashboard #referrals{overflow:hidden!important}", retries=5),
        lambda: check("marketplace visibility isolation", args.frontend + "payruxa-platform.css?v=20261226-28", marker="html body #dashboard .page-view[hidden]", absent_marker="html body #dashboard #marketplacePage{display:block!important}", retries=5),
        lambda: check("marketplace remains an initially hidden page", args.frontend + "index.html", marker='<section class="page-view" id="marketplacePage" hidden>', retries=5),
        lambda: check("rank ceiling remains Diamond at 100+", args.frontend + "index.html", marker="const RANKS=[{name:'STARTER',min:0,symbol:'🌱'},{name:'BRONZE',min:5,symbol:'🥉'},{name:'SILVER',min:15,symbol:'🥈'},{name:'GOLD',min:30,symbol:'🥇'},{name:'PLATINUM',min:50,symbol:'💠'},{name:'DIAMOND',min:100,symbol:'💎'}];", retries=5),
        lambda: check("rank selection remains capped at the final tier", args.frontend + "index.html", marker="function rankFor(n){let i=0;RANKS.forEach((r,k)=>{if(n>=r.min)i=k;});return {...RANKS[i],index:i};}", retries=5),
        lambda: check("unified platform stylesheet", args.frontend + "payruxa-platform.css?v=20261226-28", marker="PAYRUXA PLATFORM CSS — consolidated in original cascade order", retries=5),
        lambda: check("administrator frontend", args.frontend + "admin.html", marker="ADMINISTRATION CONSOLE", retries=5),
        lambda: check("web manifest", args.frontend + "manifest.webmanifest", marker='"start_url"', retries=5),
        lambda: check("Payruxa Apple home-screen icon", args.frontend + "app-icon-180.png?v=1", retries=5),
        lambda: check("Payruxa install manifest PNG icon", args.frontend + "app-icon-512.png?v=1", retries=5),
        lambda: check("service worker", args.frontend + "sw.js", marker="payruxa-shell-v124", retries=5),
        lambda: check("Supabase REST", args.supabase + "/rest/v1/", headers=headers, allowed_statuses=(200, 401), retries=5),
        lambda: check("Supabase Auth", args.supabase + "/auth/v1/health", headers=headers, retries=5),
    ]
    with ThreadPoolExecutor(max_workers=12) as executor:
        checks = list(executor.map(lambda task: task(), checks))

    report = {
        "status": "ok" if all(item["status"] == "ok" for item in checks) else "failed",
        "checked_at": int(time.time()),
        "checks": checks,
    }
    print(json.dumps(report, indent=2))
    return 0 if report["status"] == "ok" else 1


if __name__ == "__main__":
    sys.exit(main())
