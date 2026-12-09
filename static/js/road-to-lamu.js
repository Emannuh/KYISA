/* Road to Lamu (12th Edition): Lamu County map, countdown, slideshow and timeline.
   Used by public/home.html and public/lamu_2027.html. Every block is a no-op when
   its markup is missing from the page. */
/* ── Lamu County map: loads Leaflet only when the map scrolls near view ── */
(function(){
    var box = document.getElementById('lamuMap');
    if (!box) return;
    var PLACES = {
        mpeketoni: { ll: [-2.3833, 40.7000], name: 'Mpeketoni', note: 'Host town of the 12th Edition KYISA Games, 16th to 25th April 2027', venue: true },
        witu:      { ll: [-2.3889, 40.4378], name: 'Witu', note: 'On the road route from Garsen' },
        mokowe:    { ll: [-2.2333, 40.8500], name: 'Mokowe', note: 'Mainland jetty for boats from Lamu and Manda' },
        manda:     { ll: [-2.2522, 40.9131], name: 'Manda Airport', note: 'Flights into Lamu' },
        lamu:      { ll: [-2.2717, 40.9020], name: 'Lamu Old Town', note: 'UNESCO World Heritage Site' },
        shela:     { ll: [-2.2958, 40.9192], name: 'Shela', note: 'Beach village on Lamu Island' }
    };
    var CSS = { href: 'https://unpkg.com/leaflet@1.9.4/dist/leaflet.css', integrity: 'sha256-p4NxAoJBhIIN+hmNHrzRCf9tD/miZyoHS5obTRR9BMY=' };
    var JS  = { src:  'https://unpkg.com/leaflet@1.9.4/dist/leaflet.js',  integrity: 'sha256-20nQCchB9co0qIjJZRGuk2/Z9VM+kNiyxNV1lvTlZBo=' };
    var started = false;

    function load(){
        if (started) return; started = true;
        var l = document.createElement('link'); l.rel = 'stylesheet'; l.href = CSS.href; l.integrity = CSS.integrity; l.crossOrigin = '';
        document.head.appendChild(l);
        var s = document.createElement('script'); s.src = JS.src; s.integrity = JS.integrity; s.crossOrigin = ''; s.onload = build;
        s.onerror = function(){ box.querySelector('.rtl-map__loading').innerHTML = '<i class="bi bi-exclamation-circle"></i> The map could not load. <a href="https://www.openstreetmap.org/?mlat=-2.3833&mlon=40.7000#map=11/-2.3833/40.7000" target="_blank" rel="noopener">Open it on OpenStreetMap</a>'; };
        document.body.appendChild(s);
    }

    function build(){
        var L = window.L;
        var map = L.map(box, { scrollWheelZoom: false, zoomControl: false, attributionControl: true });
        L.control.zoom({ position: 'bottomright' }).addTo(map);
        // OpenStreetMap standard tiles: free, no API key. The OSM tile policy requires
        // attribution and a Referer; the site-wide policy is same-origin, so tiles alone
        // send the origin (domain only, never paths) via referrerPolicy.
        var tiles = L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
            maxZoom: 19, className: 'lm-tiles', referrerPolicy: 'strict-origin-when-cross-origin',
            attribution: '&copy; <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OpenStreetMap</a> contributors'
        }).addTo(map);
        var loading = box.querySelector('.rtl-map__loading');
        loading.style.display = 'none';
        // Fallback: if tiles fail repeatedly, hide them and show a clean message
        var tileErrors = 0;
        tiles.on('tileerror', function(){
            if (++tileErrors !== 4) return;
            map.removeLayer(tiles);
            loading.style.display = '';
            loading.classList.add('is-error');
            loading.innerHTML = '<span><i class="bi bi-map"></i> Map background unavailable right now.<br><a href="https://www.openstreetmap.org/?mlat=-2.3833&amp;mlon=40.7000#map=11/-2.3833/40.7000" target="_blank" rel="noopener">Open Lamu County on OpenStreetMap</a></span>';
        });

        // Indicative travel links (not exact roads)
        L.polyline([PLACES.witu.ll, PLACES.mpeketoni.ll, PLACES.mokowe.ll], { color: '#F9A825', weight: 3, dashArray: '8 8', opacity: .9 }).addTo(map);
        L.polyline([PLACES.mokowe.ll, PLACES.manda.ll], { color: '#1E88E5', weight: 3, dashArray: '2 8', opacity: .9 }).addTo(map);
        L.polyline([PLACES.mokowe.ll, PLACES.lamu.ll], { color: '#1E88E5', weight: 3, dashArray: '2 8', opacity: .9 }).addTo(map);

        var markers = {}, bounds = [];
        Object.keys(PLACES).forEach(function(k){
            var p = PLACES[k];
            var icon = L.divIcon({
                className: 'lm-marker' + (p.venue ? ' lm-marker--venue' : ''),
                html: p.venue ? '<span class="lm-pulse"></span><span class="lm-dot"><i class="bi bi-star-fill"></i></span><span class="lm-label">Mpeketoni</span>' : '<span class="lm-dot"></span>',
                iconSize: p.venue ? [40, 40] : [18, 18], iconAnchor: p.venue ? [20, 20] : [9, 9]
            });
            markers[k] = L.marker(p.ll, { icon: icon, title: p.name, zIndexOffset: p.venue ? 1000 : 0 }).addTo(map)
                .bindPopup('<strong>' + p.name + '</strong><br><span>' + p.note + '</span>', { className: 'lm-popup' });
            bounds.push(p.ll);
        });
        var all = L.latLngBounds(bounds).pad(0.15);
        map.fitBounds(all);
        setTimeout(function(){ map.invalidateSize(); map.fitBounds(all); }, 250);

        // Scroll-wheel zoom only after the user clicks the map
        map.on('click', function(){ map.scrollWheelZoom.enable(); });
        box.addEventListener('mouseleave', function(){ map.scrollWheelZoom.disable(); });

        var reset = box.querySelector('[data-map-reset]');
        var buttons = document.querySelectorAll('.rtl-map__list [data-place]');
        function select(k){
            buttons.forEach(function(b){ b.classList.toggle('is-active', b.dataset.place === k); });
            map.flyTo(PLACES[k].ll, k === 'mpeketoni' ? 13 : 14, { duration: 1.2 });
            markers[k].openPopup();
            reset.hidden = false;
        }
        buttons.forEach(function(b){ b.addEventListener('click', function(){ select(b.dataset.place); }); });
        reset.addEventListener('click', function(){ map.closePopup(); map.flyToBounds(all, { duration: 1 }); reset.hidden = true; buttons.forEach(function(b){ b.classList.remove('is-active'); }); });
        L.DomEvent.disableClickPropagation(reset);
    }

    if ('IntersectionObserver' in window) {
        var io = new IntersectionObserver(function(es){ es.forEach(function(e){ if (e.isIntersecting) { io.disconnect(); load(); } }); }, { rootMargin: '400px 0px' });
        io.observe(box);
    } else { load(); }
})();

/* ── Road to Lamu: countdown, background slideshow, timeline fill ── */
(function(){
    var root = document.getElementById('road-to-lamu');
    if (!root) return;
    var announced = new Date(root.dataset.announced).getTime();
    var start = new Date(root.dataset.start).getTime();
    var end = new Date(root.dataset.end).getTime();
    var label = root.querySelector('[data-rtl-label]');
    var progress = root.querySelector('[data-rtl-progress]');
    var CIRC = 2 * Math.PI * 44;
    var totalDays = Math.max(1, Math.ceil((start - announced) / 864e5));
    var units = {};
    ['days','hours','minutes','seconds'].forEach(function(u){
        var el = root.querySelector('.rtl-unit[data-unit="' + u + '"]');
        if (el) units[u] = { num: el.querySelector('.rtl-unit__num'), bar: el.querySelector('.rtl-ring__bar'), last: null };
    });
    function pad(n){ return n < 10 ? '0' + n : '' + n; }
    function set(u, value, fraction){
        var x = units[u]; if (!x) return;
        var txt = u === 'days' ? String(value) : pad(value);
        if (x.last !== txt) {
            x.num.textContent = txt;
            x.num.classList.remove('is-tick'); void x.num.offsetWidth; x.num.classList.add('is-tick');
            x.last = txt;
        }
        x.bar.style.strokeDashoffset = CIRC * (1 - Math.max(0, Math.min(1, fraction)));
    }
    function tick(){
        var now = Date.now();
        if (now >= end) {
            root.classList.add('is-over');
            label.textContent = 'Thank you, Lamu! See you at the 13th Edition';
            ['days','hours','minutes','seconds'].forEach(function(u){ set(u, 0, 1); });
            progress.style.width = '100%';
            return false;
        }
        var target = now >= start ? end : start;
        if (now >= start) { root.classList.add('is-live'); label.textContent = 'The Games are live in Mpeketoni. Time remaining'; }
        var diff = Math.max(0, target - now);
        var d = Math.floor(diff / 864e5), h = Math.floor(diff / 36e5) % 24, m = Math.floor(diff / 6e4) % 60, s = Math.floor(diff / 1e3) % 60;
        set('days', d, now >= start ? d / 10 : d / totalDays);
        set('hours', h, h / 24);
        set('minutes', m, m / 60);
        set('seconds', s, s / 60);
        var pct = now >= start ? 100 : Math.max(2, Math.min(100, (now - announced) / (start - announced) * 100));
        progress.style.width = pct.toFixed(2) + '%';
        return true;
    }
    if (tick()) { var timer = setInterval(function(){ if (!tick()) clearInterval(timer); }, 1000); }

    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

    // Background crossfade
    var slides = root.querySelectorAll('.rtl-hero__slide');
    if (slides.length > 1 && !reduce) {
        var i = 0;
        setInterval(function(){
            slides[i].classList.remove('is-active');
            i = (i + 1) % slides.length;
            slides[i].classList.add('is-active');
        }, 7000);
    }

    // Timeline fill: grows to the "now" stop when scrolled into view
    var tl = root.querySelector('[data-rtl-timeline]');
    var fill = root.querySelector('[data-rtl-fill]');
    if (tl && fill) {
        var stops = tl.querySelectorAll('.rtl-stop');
        var nowIdx = 0;
        stops.forEach(function(s, k){ if (s.classList.contains('is-now')) nowIdx = k; });
        var target = stops.length > 1 ? (nowIdx / (stops.length - 1)) * 100 : 0;
        if ('IntersectionObserver' in window && !reduce) {
            new IntersectionObserver(function(entries, obs){
                entries.forEach(function(e){ if (e.isIntersecting) { fill.style.width = target + '%'; obs.disconnect(); } });
            }, { threshold: 0.3 }).observe(tl);
        } else { fill.style.width = target + '%'; }
    }
})();
