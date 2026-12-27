'use strict';
'require view';
'require fs';
'require ui';
'require uci';
'require form';
'require poll';

// The Fortiva VPN page under Services: what the router's tunnel is doing,
// turning it on and off, an event's gift, a Premium code, links to the
// website, and the settings in /etc/config/fortiva. Everything it shows comes from "fortiva
// status", the service's own answer, so the page and the command line always
// agree.

var STATES = {
	starting: _('Starting'),
	searching: _('Connecting'),
	connected: _('Connected'),
	paused: _('Turned off'),
	offline: _('Not connected. Trying again shortly.'),
	// The backend sent no door while data is left. It has no words of its
	// own yet, and the program asks again after a wait, as when offline.
	no_doors: _('Not connected. Trying again shortly.'),
	out_of_data: _('Today\'s data is used up')
};

// The countries "A country's sites without the VPN" offers, by code, with
// their English names: every one the apps offer, named as the app names
// them in English (lib/data/country_names.dart). The router ships each
// one's lists (windows/core/cmd/geotrim). test/direct_country_test.dart
// checks this list against the app's.
var DIRECT_COUNTRIES = {
	'ad': 'Andorra',
	'ae': 'United Arab Emirates',
	'af': 'Afghanistan',
	'ag': 'Antigua & Barbuda',
	'ai': 'Anguilla',
	'al': 'Albania',
	'am': 'Armenia',
	'ao': 'Angola',
	'aq': 'Antarctica',
	'ar': 'Argentina',
	'as': 'American Samoa',
	'at': 'Austria',
	'au': 'Australia',
	'aw': 'Aruba',
	'ax': 'Åland Islands',
	'az': 'Azerbaijan',
	'ba': 'Bosnia & Herzegovina',
	'bb': 'Barbados',
	'bd': 'Bangladesh',
	'be': 'Belgium',
	'bf': 'Burkina Faso',
	'bg': 'Bulgaria',
	'bh': 'Bahrain',
	'bi': 'Burundi',
	'bj': 'Benin',
	'bl': 'St. Barthélemy',
	'bm': 'Bermuda',
	'bn': 'Brunei',
	'bo': 'Bolivia',
	'bq': 'Caribbean Netherlands',
	'br': 'Brazil',
	'bs': 'Bahamas',
	'bt': 'Bhutan',
	'bv': 'Bouvet Island',
	'bw': 'Botswana',
	'by': 'Belarus',
	'bz': 'Belize',
	'ca': 'Canada',
	'cc': 'Cocos (Keeling) Islands',
	'cd': 'Congo (DRC)',
	'cf': 'Central African Republic',
	'cg': 'Congo (Republic)',
	'ch': 'Switzerland',
	'ci': 'Côte d\'Ivoire',
	'ck': 'Cook Islands',
	'cl': 'Chile',
	'cm': 'Cameroon',
	'cn': 'China',
	'co': 'Colombia',
	'cr': 'Costa Rica',
	'cu': 'Cuba',
	'cv': 'Cape Verde',
	'cw': 'Curaçao',
	'cx': 'Christmas Island',
	'cy': 'Cyprus',
	'cz': 'Czechia',
	'de': 'Germany',
	'dj': 'Djibouti',
	'dk': 'Denmark',
	'dm': 'Dominica',
	'do': 'Dominican Republic',
	'dz': 'Algeria',
	'ec': 'Ecuador',
	'ee': 'Estonia',
	'eg': 'Egypt',
	'eh': 'Western Sahara',
	'er': 'Eritrea',
	'es': 'Spain',
	'et': 'Ethiopia',
	'fi': 'Finland',
	'fj': 'Fiji',
	'fk': 'Falkland Islands',
	'fm': 'Micronesia',
	'fo': 'Faroe Islands',
	'fr': 'France',
	'ga': 'Gabon',
	'gb': 'United Kingdom',
	'gd': 'Grenada',
	'ge': 'Georgia',
	'gf': 'French Guiana',
	'gg': 'Guernsey',
	'gh': 'Ghana',
	'gi': 'Gibraltar',
	'gl': 'Greenland',
	'gm': 'Gambia',
	'gn': 'Guinea',
	'gp': 'Guadeloupe',
	'gq': 'Equatorial Guinea',
	'gr': 'Greece',
	'gs': 'South Georgia & South Sandwich Islands',
	'gt': 'Guatemala',
	'gu': 'Guam',
	'gw': 'Guinea-Bissau',
	'gy': 'Guyana',
	'hk': 'Hong Kong',
	'hm': 'Heard & McDonald Islands',
	'hn': 'Honduras',
	'hr': 'Croatia',
	'ht': 'Haiti',
	'hu': 'Hungary',
	'id': 'Indonesia',
	'ie': 'Ireland',
	'il': 'Israel',
	'im': 'Isle of Man',
	'in': 'India',
	'io': 'British Indian Ocean Territory',
	'iq': 'Iraq',
	'ir': 'Iran',
	'is': 'Iceland',
	'it': 'Italy',
	'je': 'Jersey',
	'jm': 'Jamaica',
	'jo': 'Jordan',
	'jp': 'Japan',
	'ke': 'Kenya',
	'kg': 'Kyrgyzstan',
	'kh': 'Cambodia',
	'ki': 'Kiribati',
	'km': 'Comoros',
	'kn': 'St. Kitts & Nevis',
	'kp': 'North Korea',
	'kr': 'South Korea',
	'kw': 'Kuwait',
	'ky': 'Cayman Islands',
	'kz': 'Kazakhstan',
	'la': 'Laos',
	'lb': 'Lebanon',
	'lc': 'St. Lucia',
	'li': 'Liechtenstein',
	'lk': 'Sri Lanka',
	'lr': 'Liberia',
	'ls': 'Lesotho',
	'lt': 'Lithuania',
	'lu': 'Luxembourg',
	'lv': 'Latvia',
	'ly': 'Libya',
	'ma': 'Morocco',
	'mc': 'Monaco',
	'md': 'Moldova',
	'me': 'Montenegro',
	'mf': 'St. Martin',
	'mg': 'Madagascar',
	'mh': 'Marshall Islands',
	'mk': 'North Macedonia',
	'ml': 'Mali',
	'mm': 'Myanmar (Burma)',
	'mn': 'Mongolia',
	'mo': 'Macao',
	'mp': 'Northern Mariana Islands',
	'mq': 'Martinique',
	'mr': 'Mauritania',
	'ms': 'Montserrat',
	'mt': 'Malta',
	'mu': 'Mauritius',
	'mv': 'Maldives',
	'mw': 'Malawi',
	'mx': 'Mexico',
	'my': 'Malaysia',
	'mz': 'Mozambique',
	'na': 'Namibia',
	'nc': 'New Caledonia',
	'ne': 'Niger',
	'nf': 'Norfolk Island',
	'ng': 'Nigeria',
	'ni': 'Nicaragua',
	'nl': 'Netherlands',
	'no': 'Norway',
	'np': 'Nepal',
	'nr': 'Nauru',
	'nu': 'Niue',
	'nz': 'New Zealand',
	'om': 'Oman',
	'pa': 'Panama',
	'pe': 'Peru',
	'pf': 'French Polynesia',
	'pg': 'Papua New Guinea',
	'ph': 'Philippines',
	'pk': 'Pakistan',
	'pl': 'Poland',
	'pm': 'St. Pierre & Miquelon',
	'pn': 'Pitcairn Islands',
	'pr': 'Puerto Rico',
	'ps': 'Palestinian Territories',
	'pt': 'Portugal',
	'pw': 'Palau',
	'py': 'Paraguay',
	'qa': 'Qatar',
	're': 'Réunion',
	'ro': 'Romania',
	'rs': 'Serbia',
	'ru': 'Russia',
	'rw': 'Rwanda',
	'sa': 'Saudi Arabia',
	'sb': 'Solomon Islands',
	'sc': 'Seychelles',
	'sd': 'Sudan',
	'se': 'Sweden',
	'sg': 'Singapore',
	'sh': 'St. Helena',
	'si': 'Slovenia',
	'sj': 'Svalbard & Jan Mayen',
	'sk': 'Slovakia',
	'sl': 'Sierra Leone',
	'sm': 'San Marino',
	'sn': 'Senegal',
	'so': 'Somalia',
	'sr': 'Suriname',
	'ss': 'South Sudan',
	'st': 'São Tomé & Príncipe',
	'sv': 'El Salvador',
	'sx': 'Sint Maarten',
	'sy': 'Syria',
	'sz': 'Eswatini',
	'tc': 'Turks & Caicos Islands',
	'td': 'Chad',
	'tf': 'French Southern Territories',
	'tg': 'Togo',
	'th': 'Thailand',
	'tj': 'Tajikistan',
	'tk': 'Tokelau',
	'tl': 'Timor-Leste',
	'tm': 'Turkmenistan',
	'tn': 'Tunisia',
	'to': 'Tonga',
	'tr': 'Türkiye',
	'tt': 'Trinidad & Tobago',
	'tv': 'Tuvalu',
	'tw': 'Taiwan',
	'tz': 'Tanzania',
	'ua': 'Ukraine',
	'ug': 'Uganda',
	'um': 'U.S. Outlying Islands',
	'us': 'United States',
	'uy': 'Uruguay',
	'uz': 'Uzbekistan',
	'va': 'Vatican City',
	'vc': 'St. Vincent & Grenadines',
	've': 'Venezuela',
	'vg': 'British Virgin Islands',
	'vi': 'U.S. Virgin Islands',
	'vn': 'Vietnam',
	'vu': 'Vanuatu',
	'wf': 'Wallis & Futuna',
	'ws': 'Samoa',
	'xk': 'Kosovo',
	'ye': 'Yemen',
	'yt': 'Mayotte',
	'za': 'South Africa',
	'zm': 'Zambia',
	'zw': 'Zimbabwe'
};

// Each country's code and name, by name.
function countryChoices() {
	return Object.keys(DIRECT_COUNTRIES).map(function(code) {
		return [ code, DIRECT_COUNTRIES[code] ];
	}).sort(function(a, b) {
		return a[1].localeCompare(b[1], 'en');
	});
}

// The website's pages the page links, in English as the page is: the one
// that sells a Premium key (the Windows and Mac apps' "Buy on the website"),
// support, the privacy policy, and the Terms.
var PREMIUM_PAGE = 'https://fortivavpn.com/premium';
var SUPPORT_PAGE = 'https://fortivavpn.com/support';
var PRIVACY_PAGE = 'https://fortivavpn.com/privacy';
var TERMS_PAGE = 'https://fortivavpn.com/terms';

function readStatus() {
	return L.resolveDefault(fs.exec_direct('/usr/bin/fortiva', [ 'status' ], 'json'), null);
}

function bytes(n) {
	if (n == null || isNaN(n))
		return '-';
	var units = [ 'B', 'KB', 'MB', 'GB', 'TB' ], i = 0;
	while (n >= 1024 && i < units.length - 1) {
		n /= 1024;
		i++;
	}
	return (i > 1 ? n.toFixed(1) : Math.round(n)) + ' ' + units[i];
}

// The language of the page's dates. The page is in English only, so its
// dates are too, whatever the browser's language.
var DATE_LANG = 'en';

function when(iso) {
	if (!iso)
		return '-';
	var d = new Date(iso);
	return isNaN(d) ? '-' : d.toLocaleString(DATE_LANG);
}

// A day as the apps write it: the month's name, the day and the year. ''
// for no date.
function day(iso) {
	var d = new Date(iso || '');
	return isNaN(d) ? '' : d.toLocaleDateString(DATE_LANG, { year: 'numeric', month: 'short', day: 'numeric' });
}

// A link to one of the website's pages, opened in a new tab.
function siteLink(href, text, cls) {
	var attrs = { 'href': href, 'target': '_blank', 'rel': 'noopener' };
	if (cls)
		attrs['class'] = cls;
	return E('a', attrs, [ text ]);
}

// "By continuing you agree to the Terms", the apps' words on their first
// run (firstRunDataTerms), with the linked words (firstRunDataTermsLink)
// where the sentence puts them.
function termsLine() {
	var parts = _('By continuing you agree to the %s').split('%s');
	return E('p', { 'id': 'fortiva-terms' }, [ parts[0], siteLink(TERMS_PAGE, _('Terms')), parts[1] || '' ]);
}

function row(label, value) {
	return E('tr', { 'class': 'tr' }, [
		E('td', { 'class': 'td left', 'width': '33%' }, [ label ]),
		E('td', { 'class': 'td left' }, [ value ])
	]);
}

// The name of a location as the apps write it, "Helsinki, Finland", from the
// name the backend gives it: "Fortiva FI Helsinki", where the country is its
// code or its flag.
function placeName(label) {
	var rest = String(label || '').trim().replace(/^fortiva\s*/i, '');
	var flag = /^\uD83C([\uDDE6-\uDDFF])\uD83C([\uDDE6-\uDDFF])\s*/.exec(rest);
	var code = /^([A-Z]{2})(?:\s+|$)/.exec(rest);
	var country = '';
	if (flag) {
		country = String.fromCharCode(flag[1].charCodeAt(0) - 0xDDE6 + 65, flag[2].charCodeAt(0) - 0xDDE6 + 65);
		rest = rest.substring(flag[0].length);
	} else if (code) {
		country = code[1];
		rest = rest.substring(code[0].length);
	}
	country = DIRECT_COUNTRIES[country.toLowerCase()] || country;
	if (rest && country && rest !== country)
		return rest + ', ' + country;
	return rest || country || String(label || '');
}

// What the list of locations offers: automatic first, then each place by its
// server's id.
function locationChoices(st) {
	return [ [ '0', _('Automatic') ] ].concat((st && st.locations || []).map(function(l) {
		return [ String(l.server_id), placeName(l.label) ];
	}));
}

// What the person reads when the doors of the location they chose did not
// come. The words are the app's own (myServersPlaceUnavailable), and the
// program says the same.
var LOCATION_FAILED = _('This location is not available right now. Try again later.');

// The used-up day, in the app's words: the heading of its spent card
// (quotaLimitReached) and what it says while it waits for the reset
// (myServersBlockedWait).
var LIMIT_REACHED = _('Daily limit reached');
var LIMIT_WAIT = _('Your allowance resets automatically. Check back soon.');

// Whether the saved allowance is used up, by the program's own rule
// (Quota.OutOfData in windows/core/internal/agent/doors.go): blocked, or
// nothing left of a limited allowance. A reset time that has passed makes
// it yesterday's: while turned off the program asks the backend nothing,
// so the saved answer can be that old.
function usedUp(q, now) {
	if (!q || !(q.blocked === true || (!q.unlimited && q.limit_bytes > 0 && q.remaining_bytes <= 0)))
		return false;
	var reset = q.resets_at ? new Date(q.resets_at).getTime() : NaN;
	return isNaN(reset) || reset > now;
}

// When the allowance resets, from now, as the app's card says it
// (QuotaCard.resetLabel): in hours, and in minutes under an hour. '' when
// the backend named no time.
function resetsIn(iso, now) {
	var at = iso ? new Date(iso).getTime() : NaN;
	if (isNaN(at))
		return '';
	var ms = at - now;
	if (ms >= 3600000)
		return _('Resets in %dh').format(Math.floor(ms / 3600000));
	return _('Resets in %dm').format(Math.max(1, Math.floor(ms / 60000)));
}

// The notice above the status table while the allowance is used up, also
// while the router is turned off, from the last saved answer. Like the
// app's spent data card it says when the allowance resets, or that it
// resets by itself when the backend named no time, and it offers no
// Premium: the Premium part below keeps "Buy on the website", as the app
// offers Premium only on its own Premium card.
function limitNotice(box, st) {
	while (box.firstChild)
		box.removeChild(box.firstChild);
	var q = st && st.quota;
	if (!usedUp(q, Date.now())) {
		box.style.display = 'none';
		return;
	}
	box.appendChild(E('p', {}, [ E('strong', {}, [ LIMIT_REACHED ]) ]));
	var reset = resetsIn(q.resets_at, Date.now());
	box.appendChild(E('p', {}, [ reset || LIMIT_WAIT ]));
	box.style.display = '';
}

// --- an event's gift --------------------------------------------------------

// The app's English words for an event's gift card (eventGift* in
// lib/l10n/app_en.arb). The page is in English only, so the team's words
// are used only when they are in English.
var GIFT_TITLE = _('A gift for you');
var GIFT_BODY = _('Get %s of extra data every day until %s.');
var GIFT_BUTTON = _('Get your gift');
var GIFT_ADDED = _('Gift added: %s of extra data a day until %s.');
var GIFT_WAITING = _('Your gift is waiting');
var GIFT_GET_IT = _('Get it');
var GIFT_TRY_AGAIN = _('The gift was not added. Try again.');
var GIFT_CLOSE = _('Close');
var GIFT_PART = _('Includes a %s daily gift');
// The gift of Premium days for a router with Premium (eventGiftPremium* and
// eventGiftDays).
var GIFT_PREMIUM_BODY = _('Get %s of Premium, added after your current Premium ends. Take the gift by %s.');
var GIFT_PREMIUM_ADDED = _('Gift added: %s of Premium.');
var GIFT_PREMIUM_UNTIL = _('Your Premium now runs until %s.');
var GIFT_DAY = _('%d day');
var GIFT_DAYS = _('%d days');

// What "fortiva gift" says when the gift cannot be had: the card goes
// (ClaimGift in windows/core/internal/agent/gift.go). For the first two it
// stays gone while the page is open. For the last two the page follows the
// status: the agent leaves the gift out of it until a later answer offers
// it again. Any other error leaves the card for another try.
var GIFT_GONE = [ 'no_gift', 'ended' ];
var GIFT_REFUSED = [ 'not_eligible', 'off' ];

// Where the browser keeps the events whose card was closed, the newest 20.
var GIFT_CLOSED_KEY = 'fortiva-gift-closed';

function closedGifts() {
	try {
		var ids = JSON.parse(localStorage.getItem(GIFT_CLOSED_KEY) || '[]');
		return Array.isArray(ids) ? ids.filter(function(id) { return typeof id === 'number'; }) : [];
	} catch (e) {
		return [];
	}
}

function closeGiftFor(id) {
	var ids = closedGifts().filter(function(x) { return x !== id; });
	ids.push(id);
	try {
		localStorage.setItem(GIFT_CLOSED_KEY, JSON.stringify(ids.slice(-20)));
	} catch (e) {
		// Without storage the card stays closed until the page opens again.
	}
}

// The gift for one day as an allowance is written ("3 GB", not "3.0 GB"),
// as the app writes it (QuotaCard.giftAmountOf).
function giftAmount(n) {
	if (n >= 1073741824 && n % 1073741824 === 0)
		return (n / 1073741824) + ' GB';
	return bytes(n);
}

// A creator's code, in the app's words (lib/features/codes/code_terms.dart).
// Why the backend does not take one, by its reason.
var CODE_REFUSALS = {
	ended: _('This code has ended.'),
	paused: _('This code is paused. Try again later.'),
	not_started: _('This code has not started yet.'),
	already_used: _('This device already uses this code.'),
	one_code_only: _('This device already uses another creator\'s code.'),
	not_eligible: _('This code is only for people new to Fortiva.'),
	too_many: _('Too many tries. Wait a little and try again.')
};
var CODE_REFUSED = _('The code was not accepted. Check it and try again.');

// The terms of a creator's code from the backend's facts, a sentence each:
// what it gives, until when it can be entered, what changes next, and why
// it cannot be used. While the backend gives nothing (any mode but "on"),
// no gift and no discount.
function codeTerms(preview, now) {
	var lines = [], terms = preview.terms || {}, live = preview.mode === 'on';
	var benefits = live && Array.isArray(terms.benefits) ? terms.benefits : [];
	var find = function(kind) { return benefits.filter(function(b) { return b && b.kind === kind; })[0]; };
	var gift = find('data_gift'), discount = find('discount');
	if (gift && gift.mb_per_day > 0) {
		var amount = giftAmount(gift.mb_per_day * 1048576);
		lines.push(gift.days > 1 ? _('%s more data a day, for %d days').format(amount, gift.days)
			: gift.days === 1 ? _('%s more data a day, for 1 day').format(amount)
			: _('%s more data a day').format(amount));
	}
	if (discount && discount.pct > 0) {
		lines.push(_('%s off Premium').format(discount.pct + '%'));
		if (discount.claim_days > 0)
			lines.push(_('Buy Premium by %s to get the discount.').format(day(new Date(now + discount.claim_days * 86400000).toISOString())));
		if (discount.new_subscribers_only)
			lines.push(_('Only if you never had Premium.'));
	}
	if (!lines.length && preview.can_use && live)
		lines.push(_('This code adds nothing on this device. Entering it supports its creator.'));
	var until = day(preview.ends_at || terms.until), next = day(preview.next && preview.next.from);
	if (preview.state !== 'ended') {
		if (until)
			lines.push(_('You can enter this code until %s.').format(until));
		if (next)
			lines.push(_('Its terms change on %s.').format(next));
	}
	if (!preview.can_use)
		lines.push(CODE_REFUSALS[preview.reason || preview.state] || CODE_REFUSED);
	return lines;
}

// What the page says once a creator's code was applied.
function codeApplied(result) {
	var live = result && result.mode === 'on', gift = live && result.gift, discount = live && result.discount;
	if (gift && gift.bytes_per_day > 0 && day(gift.until))
		return _('Code applied. %s more data a day until %s.').format(giftAmount(gift.bytes_per_day), day(gift.until));
	if (discount && discount.pct > 0 && day(discount.open_until))
		return _('Code applied. %s off Premium until %s.').format(discount.pct + '%', day(discount.open_until));
	return _('Code applied.');
}

// The creator's code this router uses, as the app's Settings show it: the
// code, its gift while it runs, and its discount while it can be bought.
function yourCode(code) {
	if (!code)
		return [];
	var lines = [ _('Your code: %s').format(code.code) ];
	if (code.gift)
		lines.push(_('%s more data a day until %s').format(giftAmount(code.gift.bytes_per_day), day(code.gift.until)));
	if (code.discount)
		lines.push(_('%s off Premium until %s').format(code.discount.pct + '%', day(code.discount.open_until)));
	if (lines.length === 1)
		lines.push(_('You support this code\'s creator.'));
	return lines;
}

// When the event ends, on this computer's clock: the day as the page
// writes days, then the time on the 24 hour clock.
function giftEnd(iso) {
	var d = new Date(iso || '');
	if (isNaN(d))
		return '';
	var pad = function(n) { return (n < 10 ? '0' : '') + n; };
	return day(iso) + ' ' + pad(d.getHours()) + ':' + pad(d.getMinutes());
}

// The card's words: the team's when they came in English, part by part,
// and otherwise the app's. {amount} and {date} are filled from the
// backend's numbers. A gift of Premium days has {days} in place of
// {amount}: the number with its unit ("7 days").
function giftWords(g) {
	var text = g.text && g.text.language === 'en' ? g.text : {};
	var days = g.premium_days > 0 ? g.premium_days : 0;
	var gift = days ? (days === 1 ? GIFT_DAY : GIFT_DAYS).format(days) : giftAmount(g.bytes_per_day);
	var end = giftEnd(g.ends_at);
	var fill = function(s) { return s.replace(days ? /\{days\}/g : /\{amount\}/g, gift).replace(/\{date\}/g, end); };
	return {
		title: text.title ? fill(text.title) : GIFT_TITLE,
		body: text.body ? fill(text.body) : (days ? GIFT_PREMIUM_BODY : GIFT_BODY).format(gift, end),
		button: text.button ? fill(text.button) : GIFT_BUTTON,
		added: text.added ? fill(text.added) : (days ? GIFT_PREMIUM_ADDED : GIFT_ADDED).format(gift, end)
	};
}

// When the router's Premium ends now, under the line of a gift of Premium
// days that was taken. '' for a gift of data, and while the status names no
// end.
function giftPremiumEnd(g, st) {
	var until = g.premium_days > 0 ? day(st && st.premium_until) : '';
	return until ? GIFT_PREMIUM_UNTIL.format(until) : '';
}

// The pictures of the gift card, as the app draws them (EventPicturePainter
// in lib/widgets/event_picture.dart) and the browser extension does
// (browser/src/gift_art.js): flat shapes in the app's colours on a 100 by
// 100 grid, with a soft disc behind each. A name the page does not know is
// drawn as the gift.
var GOLD = '#f0be67', EMBER = '#f26b4a', AMBER_LIGHT = '#ff9478', GREEN = '#6cd5b3', GREEN_BRIGHT = '#9ae6cc',
	GREEN_DEEP = '#2e9c7c', SKY = '#95c4e7', SNOW = '#edf0f3', STEEL_LIGHT = '#cdd1d6', STEEL_MID = '#8a9197', DISC = '#232930';

function giftShapes(name) {
	var PI = Math.PI, cos = Math.cos, sin = Math.sin, out = [];
	var round = function(n) { return Math.round(n * 100) / 100; };
	var fill = function(color) { return { fill: color }; };
	var line = function(color, width) { return { fill: 'none', stroke: color, 'stroke-width': width, 'stroke-linecap': 'round' }; };
	var add = function(tag, attrs, paint) {
		for (var k in paint)
			attrs[k] = paint[k];
		out.push([ tag, attrs ]);
	};
	var circle = function(cx, cy, r, paint) { add('circle', { cx: round(cx), cy: round(cy), r: r }, paint); };
	var ellipse = function(l, t, r, b, paint) { add('ellipse', { cx: (l + r) / 2, cy: (t + b) / 2, rx: (r - l) / 2, ry: (b - t) / 2 }, paint); };
	var rect = function(l, t, r, b, radius, paint) {
		var attrs = { x: l, y: t, width: r - l, height: b - t };
		if (radius)
			attrs.rx = radius;
		add('rect', attrs, paint);
	};
	var segment = function(x1, y1, x2, y2, paint) { add('line', { x1: round(x1), y1: round(y1), x2: round(x2), y2: round(y2) }, paint); };
	var path = function(d, paint) { add('path', { d: d }, paint); };
	var i, a;

	circle(50, 50, 48, fill(DISC));
	switch (name) {
	case 'tree':
		rect(45, 72, 55, 84, 0, fill(STEEL_MID));
		[ [ 44, 74, 28, GREEN_DEEP ], [ 30, 58, 22, GREEN ], [ 18, 42, 15, GREEN_BRIGHT ] ].forEach(function(t) {
			path('M50 ' + t[0] + ' L' + (50 + t[2]) + ' ' + t[1] + ' L' + (50 - t[2]) + ' ' + t[1] + ' Z', fill(t[3]));
		});
		[ [ 40, 64 ], [ 60, 52 ], [ 46, 40 ] ].forEach(function(p) { circle(p[0], p[1], 3.2, fill(EMBER)); });
		var points = [];
		for (i = 0; i < 10; i++) {
			a = i * PI / 5 - PI / 2;
			var reach = i % 2 === 0 ? 8 : 8 * 0.45;
			points.push(round(50 + reach * cos(a)) + ' ' + round(16 + reach * sin(a)));
		}
		path('M' + points.join(' L') + ' Z', fill(GOLD));
		break;
	case 'snow':
		for (i = 0; i < 6; i++) {
			a = i * PI / 3 - PI / 2;
			segment(50, 50, 50 + 32 * cos(a), 50 + 32 * sin(a), line(SNOW, 4));
			var mx = 50 + 20 * cos(a), my = 50 + 20 * sin(a);
			[ -0.7, 0.7 ].forEach(function(turn) {
				segment(mx, my, mx + 10 * cos(a + turn), my + 10 * sin(a + turn), line(SKY, 3.5));
			});
		}
		circle(50, 50, 5, fill(SKY));
		break;
	case 'fireworks':
		[ [ 42, 42, 20, GOLD, 10 ], [ 68, 60, 13, EMBER, 8 ], [ 30, 70, 9, SKY, 7 ] ].forEach(function(b) {
			for (var j = 0; j < b[4]; j++) {
				var at = j * 2 * PI / b[4];
				segment(b[0] + b[2] * 0.35 * cos(at), b[1] + b[2] * 0.35 * sin(at), b[0] + b[2] * cos(at), b[1] + b[2] * sin(at), line(b[3], 3.5));
				circle(b[0] + (b[2] + 4) * cos(at), b[1] + (b[2] + 4) * sin(at), 2, fill(b[3]));
			}
		});
		break;
	case 'flowers':
		segment(50, 56, 50, 86, line(GREEN, 4));
		path('M50 76 Q64 64 70 72 Q62 82 50 76 Z', fill(GREEN_DEEP));
		for (i = 0; i < 5; i++) {
			a = i * 2 * PI / 5 - PI / 2;
			circle(50 + 14 * cos(a), 40 + 14 * sin(a), 10, fill(EMBER));
		}
		circle(50, 40, 8, fill(GOLD));
		break;
	case 'lantern':
		segment(50, 6, 50, 22, line(STEEL_LIGHT, 2.5));
		circle(50, 52, 30, { fill: GOLD, 'fill-opacity': 0.18 });
		ellipse(28, 26, 72, 78, fill(EMBER));
		ellipse(40, 26, 60, 78, line(AMBER_LIGHT, 2.5));
		segment(50, 26, 50, 78, line(AMBER_LIGHT, 2.5));
		rect(38, 20, 62, 28, 3, fill(GOLD));
		rect(38, 76, 62, 84, 3, fill(GOLD));
		segment(50, 84, 50, 94, line(GOLD, 3));
		break;
	default:
		rect(24, 46, 76, 80, 4, fill(EMBER));
		rect(20, 36, 80, 48, 4, fill(AMBER_LIGHT));
		rect(46, 36, 54, 80, 0, fill(GOLD));
		ellipse(31, 22, 50, 37, line(GOLD, 5));
		ellipse(50, 22, 69, 37, line(GOLD, 5));
		circle(50, 35, 5, fill(GOLD));
	}
	return out;
}

// The picture as SVG markup, for E(), which reads markup into nodes.
function giftSvg(name) {
	return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="48" height="48" aria-hidden="true" style="flex:none">' +
		giftShapes(name).map(function(shape) {
			return '<' + shape[0] + Object.keys(shape[1]).map(function(k) { return ' ' + k + '="' + shape[1][k] + '"'; }).join('') + '/>';
		}).join('') + '</svg>';
}

function statusRows(st) {
	if (!st)
		return [ row(_('Status'), _('The Fortiva service is not running.')) ];

	var rows = [ row(_('Status'), E('strong', {}, [ STATES[st.state] || st.state ])) ];
	if (st.state === 'connected' && st.door)
		rows.push(row(_('Location'), placeName(st.location || st.door.label) || '-'));
	var q = st.quota;
	if (q) {
		if (q.unlimited) {
			// The app's words (premiumActiveUntil) when Premium has an end.
			var until = day(st.premium_until);
			rows.push(row(_('Data'), until ? _('Unlimited data until %s').format(until) : _('Unlimited (Premium)')));
		} else {
			rows.push(row(_('Data left today'), bytes(q.remaining_bytes) + ' / ' + bytes(q.limit_bytes)));
			// The event's gift in the allowance, apart from the daily one.
			if (q.event_gift_bytes > 0)
				rows.push(row(_('Gift'), GIFT_PART.format(giftAmount(q.event_gift_bytes))));
			if (q.resets_at)
				rows.push(row(_('Data resets'), when(q.resets_at)));
		}
	}
	if (st.network)
		rows.push(row(_('Internet connection'), st.network));
	if (st.device_id)
		rows.push(row(_('Router ID'), E('code', {}, [ st.device_id.substring(0, 8) ])));
	rows.push(row(_('Version'), st.version || '-'));
	return rows;
}

return view.extend({
	load: function() {
		return Promise.all([ readStatus(), uci.load('fortiva') ]);
	},

	toggle: function(on) {
		return fs.exec_direct('/usr/bin/fortiva', [ on ? 'connect' : 'disconnect' ])
			.then(L.bind(this.refresh, this))
			.catch(function(e) { ui.addNotification(null, E('p', {}, [ e.message ]), 'error'); });
	},

	// "fortiva redeem" applies a Premium key or a gift code at once. For a
	// creator's code it answers with the terms, and only the button under
	// them sends the code again with --yes.
	redeem: function(input, seen) {
		var self = this, code = seen || (input.value || '').trim();
		if (!code)
			return Promise.resolve();
		return fs.exec_direct('/usr/bin/fortiva', seen ? [ 'redeem', code, '--yes' ] : [ 'redeem', code ], 'json').then(function(res) {
			if (res && res.preview) {
				self.showCode(input, code, res.preview);
			} else if (res && res.ok) {
				input.value = '';
				ui.addNotification(null, E('p', {}, [ res.creator ? codeApplied(res.result) : _('The code was applied to this router.') ]), 'info');
			} else {
				ui.addNotification(null, E('p', {}, [ CODE_REFUSALS[res && res.reason] || CODE_REFUSED ]), 'warning');
			}
		}).catch(function() {
			ui.addNotification(null, E('p', {}, [ _('The code could not be sent. Try again in a minute.') ]), 'error');
		}).then(L.bind(this.refresh, this));
	},

	showCode: function(input, code, preview) {
		var self = this, buttons = [ E('button', { 'class': 'btn cbi-button', 'click': ui.hideModal }, [ _('Close') ]) ];
		if (preview.can_use)
			buttons.push(' ', E('button', {
				'class': 'btn cbi-button cbi-button-action important',
				'click': ui.createHandlerFn(this, function() {
					ui.hideModal();
					return self.redeem(input, code);
				})
			}, [ _('Apply') ]));
		ui.showModal(_('Code %s').format(preview.code || code), codeTerms(preview, Date.now()).map(function(line) {
			return E('p', {}, [ line ]);
		}).concat([ E('div', { 'class': 'right' }, buttons) ]));
	},

	choose: function(select) {
		var value = select.value;
		if (!value)
			return Promise.resolve();
		// From here on the list follows what the status says is chosen.
		delete select.dataset.touched;
		return fs.exec_direct('/usr/bin/fortiva', [ 'location', value === '0' ? 'auto' : value ], 'json').then(function(res) {
			if (!res || !res.ok)
				ui.addNotification(null, E('p', {}, [ LOCATION_FAILED ]), 'warning');
		}).catch(function() {
			ui.addNotification(null, E('p', {}, [ LOCATION_FAILED ]), 'error');
		}).then(L.bind(this.refresh, this));
	},

	// "fortiva gift" takes the gift of the event in the last answer. While
	// it runs, the button shows that and does nothing more.
	takeGift: function(id) {
		var self = this;
		if (this.giftClaiming)
			return Promise.resolve();
		this.giftClaiming = id;
		this.giftFailed = 0;
		this.paintGift(this.shown);
		return fs.exec_direct('/usr/bin/fortiva', [ 'gift' ], 'json').then(function(res) {
			if (res && res.ok)
				self.giftTaken[id] = true;
			else if (res && GIFT_GONE.indexOf(res.error) >= 0)
				self.giftGone[id] = true;
			else if (!res || GIFT_REFUSED.indexOf(res.error) < 0)
				self.giftFailed = id;
		}).catch(function() {
			self.giftFailed = id;
		}).then(function() {
			self.giftClaiming = 0;
			return self.refresh();
		});
	},

	closeGift: function(id) {
		closeGiftFor(id);
		this.paintGift(this.shown);
		return Promise.resolve();
	},

	// The gift of the status, in the place the app gives it: the card until
	// it is taken or closed, then a line that says it waits, with "Get it",
	// or that it was added, until the event ends. Under a gift of Premium
	// days that was added, a second line says when Premium ends now. Drawn
	// again only when that changed, so a button in use stays as it is.
	paintGift: function(st) {
		var self = this, box = document.getElementById('fortiva-gift');
		if (!box)
			return;
		var g = st && st.gift_event;
		if (!g || !(g.id > 0) || this.giftGone[g.id]) {
			box.dataset.drawn = '';
			box.style.display = 'none';
			return;
		}
		var claimed = g.claimed === true || !!this.giftTaken[g.id];
		var view = claimed ? 'added' : closedGifts().indexOf(g.id) >= 0 ? 'waiting' : 'card';
		var claiming = this.giftClaiming === g.id, failed = !claiming && this.giftFailed === g.id;
		var premiumEnd = view === 'added' ? giftPremiumEnd(g, st) : '';
		var drawn = JSON.stringify([ g, view, claiming, failed, premiumEnd ]);
		box.style.display = '';
		if (box.dataset.drawn === drawn)
			return;
		box.dataset.drawn = drawn;
		while (box.firstChild)
			box.removeChild(box.firstChild);
		var words = giftWords(g);
		var take = function(id, label) {
			return E('button', {
				'id': id,
				'class': 'btn cbi-button cbi-button-positive' + (claiming ? ' spinning' : ''),
				'disabled': claiming ? 'disabled' : null,
				'click': ui.createHandlerFn(self, function() { return self.takeGift(g.id); })
			}, [ label ]);
		};
		if (view === 'card') {
			box.appendChild(E('div', { 'class': 'alert-message success', 'style': 'display:flex;gap:12px;align-items:flex-start' }, [
				E(giftSvg(g.picture)),
				E('div', { 'style': 'flex:1' }, [
					E('p', {}, [ E('strong', {}, [ words.title ]) ]),
					E('p', {}, [ words.body ]),
					failed ? E('p', { 'role': 'status' }, [ GIFT_TRY_AGAIN ]) : '',
					E('p', {}, [ take('fortiva-gift-take', words.button) ])
				]),
				E('button', {
					'id': 'fortiva-gift-close',
					'class': 'btn cbi-button',
					'title': GIFT_CLOSE,
					'aria-label': GIFT_CLOSE,
					'click': ui.createHandlerFn(self, function() { return self.closeGift(g.id); })
				}, [ '\u00d7' ])
			]));
		} else if (view === 'waiting') {
			box.appendChild(E('p', { 'role': failed ? 'status' : null }, [ failed ? GIFT_TRY_AGAIN : GIFT_WAITING, ' ', take('fortiva-gift-get-it', GIFT_GET_IT) ]));
		} else {
			box.appendChild(E('p', {}, [ E('strong', {}, [ words.added ]) ]));
			if (premiumEnd)
				box.appendChild(E('p', {}, [ premiumEnd ]));
		}
	},

	refresh: function() {
		var self = this;
		return readStatus().then(function(st) { self.paint(st); });
	},

	paint: function(st) {
		this.shown = st;
		this.paintGift(st);
		var limit = document.getElementById('fortiva-limit');
		if (limit)
			limitNotice(limit, st);
		var table = document.getElementById('fortiva-status');
		if (table) {
			while (table.firstChild)
				table.removeChild(table.firstChild);
			statusRows(st).forEach(function(r) { table.appendChild(r); });
		}
		var button = document.getElementById('fortiva-toggle');
		if (button) {
			var off = !st || st.state === 'paused';
			button.textContent = off ? _('Turn on') : _('Turn off');
			button.className = off ? 'btn cbi-button cbi-button-positive' : 'btn cbi-button cbi-button-negative';
			button.disabled = !st;
			button.dataset.on = off ? '1' : '0';
		}
		// The website sells a key only while the backend says Premium is on
		// sale and takes keys.
		var buy = document.getElementById('fortiva-buy');
		if (buy)
			buy.style.display = st && st.buy_on_website === true ? '' : 'none';
		var mine = document.getElementById('fortiva-code');
		if (mine) {
			while (mine.firstChild)
				mine.removeChild(mine.firstChild);
			yourCode(st && st.your_code).forEach(function(line) { mine.appendChild(E('p', {}, [ line ])); });
		}
		this.paintLocations(st);
	},

	// The list is drawn again only when it changed, so one that is open or
	// that someone is choosing from stays as it is. A choice not sent yet is
	// kept while the list still has it.
	paintLocations: function(st) {
		var box = document.getElementById('fortiva-location-box');
		var select = document.getElementById('fortiva-location');
		if (!box || !select)
			return;
		var choices = locationChoices(st);
		var picked = String(st && st.picked || 0);
		box.style.display = choices.length > 2 || picked !== '0' ? '' : 'none';
		// The program says which of the two it is: the call for the doors is
		// under way, from this page or another one, or it failed.
		document.getElementById('fortiva-location-waits').style.display = st && st.pick_waits ? '' : 'none';
		var button = document.getElementById('fortiva-location-use');
		var asking = st && st.pick_asking ? '1' : '';
		if ((button.dataset.asking || '') !== asking) {
			button.dataset.asking = asking;
			button.disabled = !!asking;
			button.className = 'btn cbi-button cbi-button-action' + (asking ? ' spinning' : '');
		}
		var drawn = JSON.stringify([ choices, picked ]);
		if (select.dataset.drawn === drawn && select.dataset.touched)
			return;
		var kept = select.dataset.touched && choices.some(function(c) { return c[0] === select.value; }) ? select.value : picked;
		if (select.dataset.drawn !== drawn) {
			select.dataset.drawn = drawn;
			while (select.firstChild)
				select.removeChild(select.firstChild);
			choices.forEach(function(c) { select.appendChild(E('option', { 'value': c[0] }, [ c[1] ])); });
		}
		if (select.value !== kept)
			select.value = kept;
	},

	render: function(data) {
		var self = this, st = data[0];
		// The gifts this page took, the ones refused to it, and the one being
		// taken or whose last try failed.
		this.giftTaken = {};
		this.giftGone = {};
		this.giftClaiming = 0;
		this.giftFailed = 0;

		var toggle = E('button', {
			'id': 'fortiva-toggle',
			'class': 'btn cbi-button',
			'click': ui.createHandlerFn(this, function(ev) {
				return self.toggle(ev.currentTarget.dataset.on === '1');
			})
		}, [ '' ]);

		var codeInput = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'placeholder': _('Premium code'),
			'autocomplete': 'off',
			'spellcheck': 'false'
		});
		var codeButton = E('button', {
			'class': 'btn cbi-button cbi-button-action',
			'click': ui.createHandlerFn(this, function() { return self.redeem(codeInput); })
		}, [ _('Apply code') ]);

		var locationSelect = E('select', {
			'id': 'fortiva-location',
			'class': 'cbi-input-select',
			'aria-label': _('Location'),
			'change': function(ev) { ev.currentTarget.dataset.touched = '1'; }
		});
		var locationButton = E('button', {
			'id': 'fortiva-location-use',
			'class': 'btn cbi-button cbi-button-action',
			'click': ui.createHandlerFn(this, function() { return self.choose(locationSelect); })
		}, [ _('Use this location') ]);

		var status = E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, [ _('Status') ]),
			// An event's gift, above the status (paintGift).
			E('div', { 'id': 'fortiva-gift', 'style': 'display:none' }),
			// LuCI's red notice, the one its own errors use.
			E('div', { 'id': 'fortiva-limit', 'class': 'alert-message error', 'role': 'status', 'style': 'display:none' }),
			E('table', { 'class': 'table', 'id': 'fortiva-status' }),
			// Under the status, above the button that turns it on.
			termsLine(),
			E('div', { 'class': 'cbi-page-actions', 'style': 'text-align:left' }, [ toggle ]),
			E('div', { 'id': 'fortiva-location-box', 'style': 'display:none' }, [
				E('h3', {}, [ _('Location') ]),
				E('div', {}, [ locationSelect, ' ', locationButton ]),
				E('p', { 'id': 'fortiva-location-waits', 'style': 'display:none' }, [ LOCATION_FAILED ])
			]),
			E('h3', {}, [ _('Premium') ]),
			E('p', {}, [ _('A Premium code from Fortiva works on this router the same way it works on a phone.') ]),
			E('div', {}, [ codeInput, ' ', codeButton ]),
			// The creator's code in use (paint).
			E('div', { 'id': 'fortiva-code' }),
			// The app's button and the line under it (premiumBuyOnWebsite,
			// premiumBuyOnWebsiteHint).
			E('div', { 'id': 'fortiva-buy', 'style': 'display:none' }, [
				E('p', {}, [ siteLink(PREMIUM_PAGE, _('Buy on the website'), 'btn cbi-button cbi-button-positive') ]),
				E('p', {}, [ _('Pay on our website to get a Premium key, then enter it here.') ])
			]),
			E('h3', {}, [ _('Help') ]),
			E('p', {}, [ siteLink(SUPPORT_PAGE, _('Support')) ]),
			E('p', {}, [ siteLink(PRIVACY_PAGE, _('Privacy Policy')) ])
		]);

		var m = new form.Map('fortiva', _('Fortiva VPN'),
			_('Every device on this network connects through Fortiva while it is on. Turn it off and the network uses its own connection.'));
		var s = m.section(form.NamedSection, 'main', 'fortiva', _('Settings'));
		s.addremove = false;

		var o = s.option(form.Flag, 'enabled', _('Start with the router'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Flag, 'dns_through_tunnel', _('Send lookups through Fortiva'),
			_('Devices on this network look up sites through Fortiva while it is connected.'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'dns', _('Lookup servers'), _('IPv4 addresses, comma separated.'));
		o.placeholder = '1.1.1.1';
		o.datatype = 'string';
		o.validate = function(id, value) {
			if (!value)
				return true;
			var ok = value.split(',').every(function(a) {
				return /^\s*(\d{1,3}\.){3}\d{1,3}\s*$/.test(a);
			});
			return ok ? true : _('Enter IPv4 addresses separated by commas.');
		};

		o = s.option(form.Flag, 'block_adult', _('Block adult content'),
			_('Known adult sites do not open on this network while Fortiva is connected. Changing this reconnects Fortiva.'));
		o.default = '0';
		o.rmempty = false;

		o = s.option(form.ListValue, 'direct_country', _("A country's sites without the VPN"),
			_("Sites and addresses in the country you pick open directly, not through Fortiva: faster, and sites that refuse visitors from abroad work. They do not use the allowance, and your internet provider can see them. Everything else stays in Fortiva. Changing this reconnects Fortiva."));
		o.value('', _('Off'));
		countryChoices().forEach(function(c) {
			o.value(c[0], c[1]);
		});
		o.default = '';
		o.rmempty = false;

		o = s.option(form.Value, 'wan', _('Internet device'),
			_('Leave empty to use the device of the default route. Set it only when the router has more than one way out.'));
		o.optional = true;
		o.placeholder = _('automatic');

		return m.render().then(function(node) {
			// Under the page's title and description, above the settings.
			node.insertBefore(status, node.querySelector('.cbi-section'));
			self.paint(st);
			poll.add(L.bind(self.refresh, self), 5);
			return node;
		});
	}
});
