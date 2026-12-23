// Builds icon-calendar.json, the dates of the automatic app icon, for both apps: node design/icon/build-calendar.mjs
// The standard icon stays all year; a themed one shows on its day only (all of December for Christmas).
// `icons`: the default first, then the ones suggested for that day; the person can give a day any other icon.
// `id`: kept in the choices people make and in the strings (m.icon.event.<id>), never change one.
// The apps take the first event whose dates hold today and whose regions hold the phone's region, else the standard icon.
import { writeFileSync, mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const FROM = 2026, TO = 2035; // Diwali and the Lunar New Year are tables: extend them to go further.
const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');

const DAY = 86_400_000;
const utc = (y, m, d) => new Date(Date.UTC(y, m - 1, d));
const shift = (date, days) => new Date(date.getTime() + days * DAY);
const iso = (date) => date.toISOString().slice(0, 10);

function easter(y) {
	const a = y % 19, b = Math.floor(y / 100), c = y % 100, d = Math.floor(b / 4), e = b % 4;
	const g = Math.floor((8 * b + 13) / 25), h = (19 * a + b - d - g + 15) % 30;
	const i = Math.floor(c / 4), k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7, m = Math.floor((a + 11 * h + 22 * l) / 451);
	return utc(y, Math.floor((h + l - 7 * m + 114) / 31), ((h + l - 7 * m + 114) % 31) + 1);
}

/** Days of year y whose date in another calendar matches. */
function daysIn(y, calendar, match) {
	const format = new Intl.DateTimeFormat(`en-u-ca-${calendar}`, { month: 'long', day: 'numeric', timeZone: 'UTC' });
	const days = [];
	for (let d = utc(y, 1, 1); d.getUTCFullYear() === y; d = shift(d, 1)) {
		const parts = Object.fromEntries(format.formatToParts(d).map((p) => [p.type, p.value]));
		if (match(parts.month, Number(parts.day))) days.push(d);
	}
	return days;
}
const around = (days, before, after) => days.map((d) => [shift(d, before), shift(d, after)]);
const DIWALI = { 2026: [11, 8], 2027: [10, 29], 2028: [10, 17], 2029: [11, 5], 2030: [10, 26], 2031: [11, 14], 2032: [11, 2], 2033: [10, 22], 2034: [11, 10], 2035: [10, 30] };

// Not Intl's chinese calendar: it is a day off when the new moon falls near midnight in Beijing (2027, 2030).
const LUNAR = { 2026: [2, 17], 2027: [2, 6], 2028: [1, 26], 2029: [2, 13], 2030: [2, 3], 2031: [1, 23], 2032: [2, 11], 2033: [1, 31], 2034: [2, 19], 2035: [2, 8] };

const FRENCH = ['FR', 'BE', 'CH', 'LU', 'MC'];
const MUSLIM = ['AE', 'AF', 'BD', 'BH', 'BN', 'DJ', 'DZ', 'EG', 'ID', 'IQ', 'IR', 'JO', 'KM', 'KW', 'LB', 'LY', 'MA', 'MR', 'MV', 'MY', 'OM', 'PK', 'PS', 'QA', 'SA', 'SD', 'SN', 'SO', 'SY', 'TN', 'TR', 'UZ', 'YE'];
const NOT_CHRISTIAN = [...MUSLIM.filter((r) => r !== 'LB'), 'IL'];
// Only where showing it on a phone's home screen is no danger to its owner.
const PRIDE = ['AD', 'AT', 'AU', 'BE', 'CA', 'CH', 'DE', 'DK', 'ES', 'FI', 'FR', 'GB', 'IE', 'IS', 'IT', 'LU', 'MC', 'MT', 'NL', 'NO', 'NZ', 'PT', 'SE', 'US', 'UY'];

const SOUTHERN = ['AR', 'AU', 'BO', 'BR', 'BW', 'CL', 'FJ', 'LS', 'MG', 'MU', 'MZ', 'NA', 'NZ', 'PE', 'PY', 'SZ', 'UY', 'ZA', 'ZM', 'ZW'];

/** Day (at UTC+1) the sun reaches a longitude: 0 March equinox, 90 June solstice, 180, 270. Good to a quarter of an hour. */
function sunAt(y, longitude) {
	const rad = Math.PI / 180;
	let time = Date.UTC(y, 2 + longitude / 30, 21);
	for (let i = 0; i < 20; i++) {
		const n = (time - Date.UTC(2000, 0, 1, 12)) / DAY, g = (357.528 + 0.9856003 * n) * rad;
		const now = 280.46 + 0.9856474 * n + 1.915 * Math.sin(g) + 0.02 * Math.sin(2 * g);
		time += ((((longitude - now + 180) % 360) + 360) % 360 - 180) * 1.0146 * DAY;
	}
	const day = new Date(time + 3_600_000);
	return utc(day.getUTCFullYear(), day.getUTCMonth() + 1, day.getUTCDate());
}
const on = (month, day) => (y) => [[utc(y, month, day), utc(y, month, day)]];
const day = (date) => (y) => around([date(y)], 0, 0);
const SEASONS = {
	spring: ['spring', 'cherry_blossom', 'easter_egg', 'rainy_day'],
	summer: ['summer', 'music_day', 'ice_cream', 'tropical', 'ocean', 'desert'],
	autumn: ['autumn', 'forest', 'rainy_day'],
	winter: ['winter', 'northern_lights', 'snow_globe', 'ugly_sweater'],
};
const season = (longitude, north, south) => [
	{ id: north, icons: SEASONS[north], notIn: SOUTHERN, dates: day((y) => sunAt(y, longitude)) },
	{ id: south, icons: SEASONS[south], in: SOUTHERN, dates: day((y) => sunAt(y, longitude)) },
];

const EVENTS = [
	{ id: 'new_year', icons: ['new_year', 'gold', 'synthwave', 'galaxy'], notIn: ['IL', 'SA'], dates: on(1, 1) },
	{ id: 'epiphany', icons: ['epiphany', 'gold'], in: [...FRENCH, 'ES', 'IT', 'PT', 'MX'], dates: on(1, 6) },
	{ id: 'lunar_new_year', icons: ['lunar_new_year', 'gold'], in: ['CN', 'HK', 'MO', 'TW', 'SG', 'VN', 'KR'], dates: day((y) => utc(y, ...LUNAR[y])) },
	{ id: 'valentine', icons: ['valentine', 'love_letter', 'candy'], notIn: NOT_CHRISTIAN, dates: on(2, 14) },
	{ id: 'carnival', icons: ['carnival', 'candy', 'pop_art'], in: [...FRENCH, 'BR', 'DE', 'ES', 'IT', 'PT'], dates: day((y) => shift(easter(y), -47)) },
	{ id: 'st_patrick', icons: ['st_patrick', 'forest', 'gold'], in: ['IE', 'GB', 'US', 'CA', 'AU', 'NZ'], dates: on(3, 17) },
	{ id: 'easter', icons: ['easter_bunny', 'easter_egg', 'spring'], notIn: NOT_CHRISTIAN, dates: day(easter) },
	{ id: 'april_fools', icons: ['april_fools', 'glitch', 'ocean'], in: [...FRENCH, 'IT', 'CA'], dates: on(4, 1) },
	{ id: 'pride', icons: ['pride', 'holographic', 'candy'], in: PRIDE, dates: on(6, 28) },
	{ id: 'bastille_day', icons: ['bastille_day', 'summer'], in: ['FR'], dates: on(7, 14) },
	{ id: 'back_to_school', icons: ['back_to_school', 'blueprint'], in: FRENCH, dates: on(9, 1) },
	{ id: 'halloween', icons: ['pumpkin', 'ghost', 'vampire', 'full_moon', 'slime', 'spider_web'], notIn: NOT_CHRISTIAN, dates: on(10, 31) },
	{ id: 'dia_de_muertos', icons: ['dia_de_muertos', 'pumpkin'], in: ['MX'], dates: on(11, 2) },
	{ id: 'diwali', icons: ['diwali', 'gold'], in: ['IN', 'NP', 'LK', 'SG', 'MU', 'FJ', 'TT', 'GY', 'SR'], dates: day((y) => utc(y, ...DIWALI[y])) },
	// The first day.
	{ id: 'hanukkah', icons: ['hanukkah', 'gold'], in: ['IL'], dates: (y) => around(daysIn(y, 'hebrew', (m, d) => m === 'Kislev' && d === 25), 0, 0) },
	{ id: 'ramadan', icons: ['ramadan', 'gold', 'desert'], in: MUSLIM, dates: (y) => around(daysIn(y, 'islamic-umalqura', (m, d) => m === 'Ramadan' && d === 1), 0, 0) },
	...season(0, 'spring', 'autumn'),
	...season(90, 'summer', 'winter'),
	...season(180, 'autumn', 'spring'),
	...season(270, 'winter', 'summer'),
	{ id: 'advent', icons: ['christmas_tree', 'gingerbread', 'candy_cane', 'snow_globe', 'ugly_sweater', 'gift', 'christmas'], notIn: NOT_CHRISTIAN, dates: (y) => [[utc(y, 12, 1), utc(y, 12, 14)]] },
	{ id: 'christmas', icons: ['christmas', 'christmas_tree', 'gift', 'snow_globe', 'gingerbread', 'candy_cane', 'ugly_sweater'], notIn: NOT_CHRISTIAN, dates: (y) => [[utc(y, 12, 15), utc(y, 12, 31)]] },
];

const events = EVENTS.map(({ id, icons, dates, ...regions }) => {
	const ranges = [];
	for (let y = FROM; y <= TO; y++) {
		for (const [from, to] of dates(y)) ranges.push([iso(from), iso(to)]);
	}
	if (ranges.length < TO - FROM + 1) throw new Error(`${id}: only ${ranges.length} ranges`);
	return { id, icons, ...regions, dates: ranges };
});

const json = '{"events": [\n' + events.map((e) => JSON.stringify(e)).join(',\n') + '\n]}\n';
for (const file of ['ios/Tipsarr/Tipsarr/Resources/icon-calendar.json', 'android/app/src/main/res/raw/icon_calendar.json']) {
	mkdirSync(dirname(resolve(root, file)), { recursive: true });
	writeFileSync(resolve(root, file), json);
}
console.log(`${events.length} events, ${FROM}-${TO}`);
