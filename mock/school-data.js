// Erfundene Beispielschule für Tests und Demo. Erzeugt deterministisch einen Wochenplan ohne
// Doppelbelegungen sowie ein paar Vertretungen, Ausfälle und Raumänderungen.

export const TIME_GRID = [
  ['08:00', '08:45'], ['08:50', '09:35'], ['09:55', '10:40'], ['10:45', '11:30'],
  ['11:50', '12:35'], ['12:40', '13:25'], ['13:35', '14:20'], ['14:25', '15:10'],
];

export const SUBJECTS = [
  ['D', 'Deutsch'], ['M', 'Mathematik'], ['E', 'Englisch'], ['BIO', 'Biologie'], ['PH', 'Physik'], ['CH', 'Chemie'],
  ['GE', 'Geschichte'], ['EK', 'Erdkunde'], ['KU', 'Kunst'], ['MU', 'Musik'], ['SP', 'Sport'], ['INF', 'Informatik'],
].map(([name, longName], i) => ({ id: 100 + i, name, longName, active: true, displayAllowed: true, foreColor: '000000', backColor: ['f9d5d3', 'd3e4f9', 'd9f2d3', 'f6efc9', 'e6d3f9', 'd3f6f2'][i % 6] }));

// Oberstufe: in jeder Jahrgangsstufe ein Kurs „ML1“ – gleiches Kürzel, verschiedene Fächer
export const COURSES = { 6: { id: 306, name: 'ML1', longName: 'Mathematik LK', departments: ['MSS 11'], active: true, displayAllowed: true, foreColor: '000000', backColor: 'd3e4f9' },
  7: { id: 307, name: 'ML1', longName: 'Mathematik LK', departments: ['MSS 12'], active: true, displayAllowed: true, foreColor: '000000', backColor: 'd3e4f9' } };
SUBJECTS.push(...Object.values(COURSES));

export const TEACHERS = [
  ['MÜL', 'Anna', 'Müller', [0, 6]], ['SCH', 'Jonas', 'Schmidt', [1, 4]], ['WEB', 'Clara', 'Weber', [2, 0]],
  ['FIS', 'Paul', 'Fischer', [3, 5]], ['MEY', 'Lea', 'Meyer', [1, 11]], ['WAG', 'Tim', 'Wagner', [10, 7]],
  ['BEC', 'Sofia', 'Becker', [8, 9]], ['HOF', 'Lukas', 'Hoffmann', [2, 6]], ['SCU', 'Mia', 'Schulz', [4, 5]],
  ['KOC', 'Ben', 'Koch', [7, 0]], ['RIC', 'Emma', 'Richter', [3, 1]], ['KLE', 'Noah', 'Klein', [11, 10]],
].map(([name, firstName, lastName, subj], i) => ({ id: 1 + i, name, firstName, lastName, subjectIdx: subj, active: true, displayAllowed: true, departmentIds: [] }));

export const CLASSES = ['5a', '5b', '6a', '7b', '8a', '9c', '10a'].map((name, i) => ({ id: 1 + i, name, longName: `Klasse ${name}`, active: true, displayable: true, departmentId: 1 }));

// Oberstufe: Jahrgangsstufe als eigene „Klasse“, deren Plan alle Kurse der Stufe enthält (mit Lehrkräften).
// Die Schüler hängen an einer Stammgruppe (10a), deren eigener Plan nur die AG zeigt.
// Benannt wie an der Schule des Nutzers: nur die Stufennummer („11“, „12“, „13“)
export const GRADE_CLASSES = [{ id: 8, name: '10', longName: '10', active: true, displayable: true, departmentId: 1, gradeOf: 7 }];

export const ROOMS = ['101', '102', '103', '104', '105', '201', '202', '203', 'BIO1', 'PH1', 'TH', 'INF1'].map((name, i) => ({
  id: 200 + i, name, longName: { TH: 'Turnhalle', BIO1: 'Biologie-Labor', PH1: 'Physiksaal', INF1: 'Computerraum' }[name] || `Raum ${name}`, active: true, displayAllowed: true,
}));

export const STUDENTS = [
  { id: 501, firstName: 'Lina', lastName: 'Beispiel', klasseId: 1 },
  { id: 502, firstName: 'Max', lastName: 'Muster', klasseId: 3 },
  { id: 503, firstName: 'Mia', lastName: 'Oberstufe', klasseId: 7 },
];

export const HOLIDAYS = [{ id: 1, name: 'Buß', longName: 'Buß- und Bettag', startDate: '2026-11-18', endDate: '2026-11-18' }];

const dayNumber = (date) => Math.round(Date.parse(`${date}T12:00:00Z`) / 86400000);
const weekday = (date) => (new Date(`${date}T12:00:00Z`).getUTCDay() + 6) % 7; // 0 = Montag
const hash = (s) => [...s].reduce((h, c) => (h * 31 + c.charCodeAt(0)) >>> 0, 7);

export function isHoliday(date) {
  return HOLIDAYS.some((h) => date >= h.startDate && date <= h.endDate);
}

/** Alle Stunden eines Tages (über alle Klassen). */
export function lessonsOn(date) {
  const d = weekday(date);
  if (d > 4 || isHoliday(date)) return [];
  const out = [];
  CLASSES.forEach((cls, c) => {
    const units = 5 + (c % 3) + (d === 4 ? -1 : 0);
    for (let u = 0; u < units; u++) {
      const k = (d * 5 + u * 3) % TEACHERS.length;
      const t = TEACHERS[(c + k) % TEACHERS.length];
      const subject = SUBJECTS[t.subjectIdx[(d + u) % 2]];
      const room = ROOMS[(c + k) % ROOMS.length];
      const id = dayNumber(date) * 1000 + c * 10 + u;
      const lesson = {
        id, lessonId: c * 100 + t.id, date, unit: u, start: TIME_GRID[u][0], end: TIME_GRID[u][1],
        klasse: cls, teacher: t, subject: (u === 1 && COURSES[cls.id]) || subject, room, status: 'REGULAR', orgTeacher: null, orgRoom: null, text: {},
      };
      const h = hash(`${date}|${cls.name}|${u}`) % 29;
      if (h === 0) {
        lesson.status = 'CANCELLED';
        lesson.text.substitution = 'Entfall';
      } else if (h === 1) {
        lesson.status = 'CHANGED';
        lesson.orgTeacher = t;
        lesson.teacher = TEACHERS[(TEACHERS.indexOf(t) + 6) % TEACHERS.length];
        lesson.text.substitution = `Vertretung für ${t.name}`;
      } else if (h === 2) {
        lesson.status = 'CHANGED';
        lesson.orgRoom = room;
        lesson.room = ROOMS[(ROOMS.indexOf(room) + 6) % ROOMS.length];
        lesson.text.substitution = 'Raumänderung';
      }
      if (u === 1 && d === 2) lesson.text.lesson = 'Bitte Atlas mitbringen';
      out.push(lesson);
    }
  });
  return out;
}

/** Pausenaufsichten (nur im Lehrerplan sichtbar) */
export function supervisionsOn(date) {
  const d = weekday(date);
  if (d > 4 || isHoliday(date)) return [];
  return TEACHERS.filter((t) => (t.id + d) % 4 === 0).map((t) => ({
    id: dayNumber(date) * 1000 + 800 + t.id, date, teacher: t, start: '09:35', end: '09:55', area: 'Pausenhof',
  }));
}
