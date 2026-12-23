// Builds icon-calendar.json, the dates of the automatic app icon, for both apps: node design/icon/build-calendar.mjs
// The apps take the first event whose dates hold today and whose regions hold the phone's region, else the season.
// So events are listed by priority: the short ones before the long ones they fall in.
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
const fixed = (m1, d1, m2, d2) => (y) => [[utc(y, m1, d1), utc(m2 < m1 ? y + 1 : y, m2, d2)]];
const DIWALI = { 2026: [11, 8], 2027: [10, 29], 2028: [10, 17], 2029: [11, 5], 2030: [10, 26], 2031: [11, 14], 2032: [11, 2], 2033: [10, 22], 2034: [11, 10], 2035: [10, 30] };

// Not Intl's chinese calendar: it is a day off when the new moon falls near midnight in Beijing (2027, 2030).
const LUNAR = { 2026: [2, 17], 2027: [2, 6], 2028: [1, 26], 2029: [2, 13], 2030: [2, 3], 2031: [1, 23], 2032: [2, 11], 2033: [1, 31], 2034: [2, 19], 2035: [2, 8] };

const FRENCH = ['FR', 'BE', 'CH', 'LU', 'MC'];
const MUSLIM = ['AE', 'AF', 'BD', 'BH', 'BN', 'DJ', 'DZ', 'EG', 'ID', 'IQ', 'IR', 'JO', 'KM', 'KW', 'LB', 'LY', 'MA', 'MR', 'MV', 'MY', 'OM', 'PK', 'PS', 'QA', 'SA', 'SD', 'SN', 'SO', 'SY', 'TN', 'TR', 'UZ', 'YE'];
const NOT_CHRISTIAN = [...MUSLIM.filter((r) => r !== 'LB'), 'IL'];
// Only where showing it on a phone's home screen is no danger to its owner.
const PRIDE = ['AD', 'AT', 'AU', 'BE', 'CA', 'CH', 'DE', 'DK', 'ES', 'FI', 'FR', 'GB', 'IE', 'IS', 'IT', 'LU', 'MC', 'MT', 'NL', 'NO', 'NZ', 'PT', 'SE', 'US', 'UY'];

const EVENTS = [
	{ icon: 'april_fools', in: [...FRENCH, 'IT', 'CA'], dates: fixed(4, 1, 4, 1) },
	{ icon: 'dia_de_muertos', in: ['MX'], dates: fixed(10, 31, 11, 2) },
	{ icon: 'diwali', in: ['IN', 'NP', 'LK', 'SG', 'MU', 'FJ', 'TT', 'GY', 'SR'], dates: (y) => around([utc(y, ...DIWALI[y])], -2, 2) },
	// From the first evening (24 Kislev) to the eighth day.
	{ icon: 'hanukkah', in: ['IL'], dates: (y) => around(daysIn(y, 'hebrew', (m, d) => m === 'Kislev' && d === 24), 0, 8) },
	{ icon: 'bastille_day', in: ['FR'], dates: fixed(7, 12, 7, 15) },
	{ icon: 'st_patrick', in: ['IE', 'GB', 'US', 'CA', 'AU', 'NZ'], dates: fixed(3, 15, 3, 17) },
	{ icon: 'music_day', in: FRENCH, dates: fixed(6, 19, 6, 22) },
	{ icon: 'valentine', notIn: NOT_CHRISTIAN, dates: fixed(2, 11, 2, 14) },
	{ icon: 'carnival', in: [...FRENCH, 'BR', 'DE', 'ES', 'IT', 'PT'], dates: (y) => around([easter(y)], -51, -47) },
	{ icon: 'lunar_new_year', in: ['CN', 'HK', 'MO', 'TW', 'SG', 'VN', 'KR'], dates: (y) => around([utc(y, ...LUNAR[y])], -1, 7) },
	{ icon: 'easter_bunny', notIn: NOT_CHRISTIAN, dates: (y) => around([easter(y)], -7, 1) },
	{ icon: 'new_year', notIn: ['IL', 'SA'], dates: fixed(12, 27, 1, 2) },
	{ icon: 'epiphany', in: [...FRENCH, 'ES', 'IT', 'PT', 'MX'], dates: fixed(1, 3, 1, 8) },
	{ icon: 'ramadan', in: MUSLIM, dates: (y) => {
		// One range per Ramadan: two can start in the same year (2030), and one can run into the next.
		const starts = daysIn(y, 'islamic-umalqura', (m, d) => m === 'Ramadan' && d === 1);
		return starts.map((s) => {
			const next = [28, 29, 30].map((n) => shift(s, n)).find((d) => new Intl.DateTimeFormat('en-u-ca-islamic-umalqura', { month: 'long', timeZone: 'UTC' }).format(d).startsWith('Shawwal'));
			return [s, shift(next, -1)];
		});
	} },
	{ icon: 'christmas', notIn: NOT_CHRISTIAN, dates: fixed(12, 15, 12, 26) },
	{ icon: 'christmas_tree', notIn: NOT_CHRISTIAN, dates: fixed(12, 1, 12, 14) },
	{ icon: 'pumpkin', notIn: NOT_CHRISTIAN, dates: fixed(10, 20, 10, 31) },
	{ icon: 'back_to_school', in: FRENCH, dates: fixed(9, 1, 9, 7) },
	{ icon: 'cherry_blossom', in: ['JP', 'KR'], dates: fixed(3, 22, 4, 12) },
	{ icon: 'pride', in: PRIDE, dates: fixed(6, 1, 6, 30) },
];

const events = EVENTS.map(({ icon, dates, ...regions }) => {
	const ranges = [];
	for (let y = FROM - 1; y <= TO; y++) {
		if (y < FROM && icon !== 'new_year') continue;
		for (const [from, to] of dates(y)) ranges.push([iso(from), iso(to)]);
	}
	if (ranges.length < TO - FROM + 1) throw new Error(`${icon}: only ${ranges.length} ranges`);
	return { icon, ...regions, dates: ranges };
});

const calendar = {
	events,
	// First day (month-day) of each season in the northern hemisphere.
	seasons: [['03-20', 'spring'], ['06-21', 'summer'], ['09-22', 'autumn'], ['12-21', 'winter']],
	southern: ['AR', 'AU', 'BO', 'BR', 'BW', 'CL', 'FJ', 'LS', 'MG', 'MU', 'MZ', 'NA', 'NZ', 'PE', 'PY', 'SZ', 'UY', 'ZA', 'ZM', 'ZW'],
};
const json = '{\n"events": [\n' + events.map((e) => JSON.stringify(e)).join(',\n') + `\n],\n"seasons": ${JSON.stringify(calendar.seasons)},\n"southern": ${JSON.stringify(calendar.southern)}\n}\n`;
for (const file of ['ios/Tipsarr/Tipsarr/Resources/icon-calendar.json', 'android/app/src/main/res/raw/icon_calendar.json']) {
	mkdirSync(dirname(resolve(root, file)), { recursive: true });
	writeFileSync(resolve(root, file), json);
}
console.log(`${events.length} events, ${FROM}-${TO}`);
