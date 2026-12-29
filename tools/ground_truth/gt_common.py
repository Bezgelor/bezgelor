"""Shared helpers for the ground-truth tools: paths, our data, and the polite Wayback client.

Raw pages are cached OUTSIDE the repository (default $XDG_DATA_HOME/bezgelor/re/ground-truth-cache,
override with GT_CACHE). Nothing fetched is ever written under the repository except the
facts that tools/ground_truth/build_facts.py extracts.
"""
import json
import os
DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')  # external inputs live here by default
import random
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import urllib.robotparser

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
DATA = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data')
FACTS = os.path.join(DATA, 'ground_truth')
CACHE = os.path.expanduser(os.environ.get('GT_CACHE') or os.path.join(DATA_HOME, 're', 'ground-truth-cache'))
UA = 'BezgelorGroundTruth/1.0 (research harvester for the Bezgelor WildStar emulator; https://github.com/Bezgelor/bezgelor)'
WAYBACK = 'https://web.archive.org'


def jload(name):
    # An extracted client table comes from the extracted directory when it is there, else from
    # priv/data (the order of BezgelorData.DataDir.resolve/1). The extracted directory is
    # BEZGELOR_DATA_DIR, else DATA_HOME/data, as BezgelorData.DataDir.extracted/0.
    extracted = os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(DATA_HOME, 'data')
    path = os.path.join(extracted, name) if os.path.isfile(os.path.join(extracted, name)) else os.path.join(DATA, name)
    with open(path, encoding='utf8') as f:
        return json.load(f)


def clean_text(s):
    """Strip the client's {p:...} / {s:...} markup from a localized string."""
    if s is None:
        return None
    # {p:Plural form} and similar are grammar hints for other forms of the word, not part of the name
    s = re.sub(r'\{[a-z]:[^}]*\}', '', s)
    return s.strip()


def slugify(name):
    """Jabbithole slug stem for a name: lower case, apostrophes dropped, other runs of non-alphanumerics a dash."""
    s = name.lower().replace("'", '').replace('’', '')
    s = re.sub(r'[^a-z0-9]+', '-', s).strip('-')
    return s


def norm_name(name):
    return re.sub(r'[^a-z0-9]+', ' ', (name or '').lower().replace("'", '')).strip()


class Polite:
    """One-at-a-time Wayback client: fixed minimum interval, jitter, backoff on 429/5xx, robots respected."""

    def __init__(self, interval=2.0, retries=5):
        self.interval = interval
        self.base_interval = interval
        self.retries = retries
        self.last = 0.0
        self.requests = 0
        self.robots = None
        self.site_rules = {}

    # -- robots -----------------------------------------------------------------
    def load_robots(self):
        """robots.txt of web.archive.org (404 means no rules) and the archived copy of jabbithole's."""
        if self.robots is not None:
            return
        self.robots = urllib.robotparser.RobotFileParser()
        status, body, _ = self._get(WAYBACK + '/robots.txt', robots=True)
        if status == 200:
            self.robots.parse(body.decode('utf8', 'replace').splitlines())
        else:
            self.robots.parse([])

    def allowed(self, url):
        self.load_robots()
        return self.robots.can_fetch(UA, url)

    def site_allowed(self, host, path, wayback_ts='2017'):
        """The archived site's own robots.txt (as it stood), fetched once through the archive."""
        if host not in self.site_rules:
            rp = urllib.robotparser.RobotFileParser()
            status, body, _ = self._get('%s/web/%sid_/http://%s/robots.txt' % (WAYBACK, wayback_ts, host), robots=True)
            rp.parse(body.decode('utf8', 'replace').splitlines() if status == 200 else [])
            self.site_rules[host] = rp
        return self.site_rules[host].can_fetch(UA, 'http://%s%s' % (host, path))

    # -- fetching ---------------------------------------------------------------
    def _sleep(self):
        wait = self.interval + random.uniform(0, self.interval * 0.25) - (time.time() - self.last)
        if wait > 0:
            time.sleep(wait)

    def _get(self, url, robots=False, follow=3):
        """GET with redirects followed by hand (each hop is a paced request). Returns (status, body, final_url)."""
        for attempt in range(self.retries):
            self._sleep()
            self.last = time.time()
            self.requests += 1
            req = urllib.request.Request(url, headers={'User-Agent': UA, 'Accept-Encoding': 'identity'})
            try:
                opener = urllib.request.build_opener(_NoRedirect)
                with opener.open(req, timeout=60) as r:
                    return r.status, r.read(), url
            except urllib.error.HTTPError as e:
                if e.code in (301, 302, 303, 307, 308) and follow > 0:
                    loc = urllib.parse.urljoin(url, e.headers.get('Location', ''))
                    if not loc:
                        return e.code, b'', url
                    return self._get(loc, robots=robots, follow=follow - 1)
                if e.code == 404 or e.code == 403 or e.code == 410:
                    return e.code, b'', url
                if e.code == 429 or e.code >= 500:
                    # slow down for the rest of the run, and wait before retrying
                    self.interval = min(self.interval * 1.5, 20.0)
                    back = min(30 * (2 ** attempt), 600)
                    print('  HTTP %d from %s; waiting %ds, interval now %.1fs' % (e.code, url[:90], back, self.interval), file=sys.stderr)
                    time.sleep(back)
                    continue
                return e.code, b'', url
            except (urllib.error.URLError, TimeoutError, ConnectionError, OSError) as e:
                # a refused connection is the archive's balancer shedding load, not a ban: short wait, then longer
                back = min(5 * (2 ** attempt), 300)
                print('  network error %s; waiting %ds' % (e, back), file=sys.stderr)
                time.sleep(back)
        return 0, b'', url

    def get(self, url):
        if not self.allowed(url):
            return -1, b'', url
        return self._get(url)


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


def cache_path(*parts):
    p = os.path.join(CACHE, *parts)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    return p


def snap_url(ts, original):
    """Raw (id_) Wayback URL of one snapshot."""
    return '%s/web/%sid_/%s' % (WAYBACK, ts, original)


def instance_files():
    """The instance definitions in priv/data/instances, by file name: only the *.json files, since the
    folder also holds directories (holotable/)."""
    d = os.path.join(DATA, 'instances')
    return sorted(f for f in os.listdir(d) if f.endswith('.json') and os.path.isfile(os.path.join(d, f)))
