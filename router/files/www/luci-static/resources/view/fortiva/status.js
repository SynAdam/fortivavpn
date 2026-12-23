'use strict';
'require view';
'require fs';
'require ui';
'require uci';
'require form';
'require poll';

// The Fortiva VPN page under Services: what the router's tunnel is doing,
// turning it on and off, a Premium code, links to the website, and the
// settings in /etc/config/fortiva. Everything it shows comes from "fortiva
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

	redeem: function(input) {
		var code = (input.value || '').trim();
		if (!code)
			return Promise.resolve();
		return fs.exec_direct('/usr/bin/fortiva', [ 'redeem', code ], 'json').then(function(res) {
			if (res && res.ok) {
				input.value = '';
				ui.addNotification(null, E('p', {}, [ _('The code was applied to this router.') ]), 'info');
			} else {
				ui.addNotification(null, E('p', {}, [ _('The code was not accepted. Check it and try again.') ]), 'warning');
			}
		}).catch(function() {
			ui.addNotification(null, E('p', {}, [ _('The code could not be sent. Try again in a minute.') ]), 'error');
		}).then(L.bind(this.refresh, this));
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

	refresh: function() {
		var self = this;
		return readStatus().then(function(st) { self.paint(st); });
	},

	paint: function(st) {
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
