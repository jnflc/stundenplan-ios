#!/usr/bin/env node
// Nachbau der WebUntis-Schnittstellen, soweit die App sie anspricht.
// Nur für Tests/Demo – keine echten Daten.
//
// Benutzer:  lehrer/lehrer (alles sichtbar), schueler/schueler (Lehrer- und Raumpläne gesperrt),
//            eltern/eltern (Kind Lina, 5a), zweifa/zweifa (verlangt 2FA-Code 123456)
import { createServer } from 'node:http';
import { randomBytes, createHmac } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { TIME_GRID, SUBJECTS, TEACHERS, CLASSES as BASE_CLASSES, GRADE_CLASSES, ROOMS, STUDENTS, HOLIDAYS, lessonsOn, supervisionsOn } from './school-data.js';

// TOTP (RFC 6238) wie in der App: Base32-Schlüssel, HMAC-SHA1, 30 Sekunden, 6 Stellen
function totp(secret, timeMs) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  let bits = 0; let value = 0; const key = [];
  for (const ch of String(secret).toUpperCase().replace(/[^A-Z2-7]/g, '')) {
    value = (value << 5) | alphabet.indexOf(ch); bits += 5;
    if (bits >= 8) { key.push((value >>> (bits - 8)) & 0xff); bits -= 8; }
  }
  const msg = Buffer.alloc(8);
  msg.writeBigUInt64BE(BigInt(Math.floor(timeMs / 30000)));
  const h = createHmac('sha1', Buffer.from(key)).update(msg).digest();
  const off = h[h.length - 1] & 0x0f;
  return (h.readUInt32BE(off) & 0x7fffffff) % 1_000_000;
}

const CLASSES = [...BASE_CLASSES, ...GRADE_CLASSES.map(({ gradeOf, ...c }) => c)];
const GRADE_OF = Object.fromEntries(GRADE_CLASSES.map((g) => [g.id, g.gradeOf]));

export const SCHOOL = 'demo-gymnasium';
export const USERS = {
  lehrer: { password: 'lehrer', secret: 'JBSWY3DPEHPK3PXPJBSWY3DP', role: 'TEACHER', elemType: 'TEACHER', elemId: 1, displayName: 'Anna Müller', seeTeachers: true },
  schueler: { password: 'schueler', secret: 'KRSXG5CTMVRXEZLUKRSXG5CT', role: 'STUDENT', elemType: 'STUDENT', elemId: 501, displayName: 'Lina Beispiel', klassenIds: [1], seeTeachers: false },
  eltern: { password: 'eltern', secret: 'MFRGGZDFMZTWQ2LKMFRGGZDF', role: 'PARENT', elemType: 'PARENT', elemId: 9001, displayName: 'Familie Beispiel', children: [STUDENTS[0]], klassenIds: [1], seeTeachers: false },
  zweifa: { password: 'zweifa', twoFactor: '123456', secret: 'GEZDGNBVGY3TQOJQGEZDGNBV', role: 'STUDENT', elemType: 'STUDENT', elemId: 502, displayName: 'Max Muster', klassenIds: [3], seeTeachers: false },
  // Schule wie beim Nutzer: Menü bietet keine Lehrer an und die Stammdaten enthalten keine,
  // der Lehrer-Filter liefert aber die volle Liste und Lehrerpläne sind abrufbar (wie in der App).
  // Außerdem: der eigene Schülerplan kommt ohne Lehrkräfte (im Klassenplan stehen sie).
  // Oberstufe (MSS): Kurse hängen an keiner Klasse – der Klassenplan von 10a zeigt nur die AG (1. Stunde),
  // die Kurse stehen nur in den Fachplänen und im (lehrerlosen) eigenen Plan.
  mss: { password: 'mss', secret: 'MNXW24DMMVZWK3TUMNXW24DM', role: 'STUDENT', elemType: 'STUDENT', elemId: 503, displayName: 'Mia Oberstufe', klassenIds: [7], seeTeachers: false, teacherFilter: true, ownPlanWithoutTeachers: true, mssClassIds: [7] },
  // Wie an der Schule des Nutzers (Bericht der Fehlersuche): WebUntis nennt keine Klasse (klassenIds leer),
  // die eigenen Stunden tragen weder Lehrkraft noch Klasse, Fachpläne sind gesperrt – die Kurse stehen mit
  // Lehrkraft und gleicher Period-ID nur im Plan der Stufe „10“.
  oberstufe: { password: 'oberstufe', secret: 'N5RGK4TTORSWMZLON5RGK4TT', role: 'STUDENT', elemType: 'STUDENT', elemId: 503, displayName: 'Mia (Oberstufe)', klassenIds: [], seeTeachers: false, teacherFilter: true, ownPlanWithoutTeachers: true, ownPlanWithoutClasses: true, mssClassIds: [7], noSubjectPlans: true, bandWithClasses: [1, 2, 3, 4, 5, 6] },
  appschule: { password: 'appschule', secret: 'NFXHA5LUNBSW45DFNFXHA5LU', role: 'STUDENT', elemType: 'STUDENT', elemId: 501, displayName: 'Lina (App-Schule)', klassenIds: [1], seeTeachers: false, teacherFilter: true, teacherTimetable: true, ownPlanWithoutTeachers: true },
};

const pad = (n) => String(n).padStart(2, '0');
const range = (start, end) => {
  const out = [];
  for (let d = new Date(`${start}T12:00:00Z`); d <= new Date(`${end}T12:00:00Z`); d.setUTCDate(d.getUTCDate() + 1)) out.push(d.toISOString().slice(0, 10));
  return out;
};
// Viele Schulen liefern über REST bei Lehrkräften nur den Nachnamen (Option surnamesOnly)
const style = { surnamesOnly: false, teacherPlanWithoutClasses: false };
const ref = (o, type) => ({
  id: o.id,
  shortName: o.name,
  longName: type === 'TEACHER' ? (style.surnamesOnly ? o.lastName : `${o.firstName} ${o.lastName}`) : o.longName,
  displayName: type === 'TEACHER' ? (style.surnamesOnly ? o.lastName : `${o.lastName}, ${o.firstName}`) : o.longName || o.name,
});
// Ressourcen in Stundenplan-Einträgen haben keine ID – nur Namen
const entryRes = (o, type, status = 'REGULAR') => {
  const { id, ...names } = ref(o, type);
  return { ...names, type, status, displayNameLabel: 'NAME' };
};

function masterData(user) {
  return {
    timeStamp: Date.now(),
    klassen: CLASSES,
    teachers: user.seeTeachers ? TEACHERS.map(({ subjectIdx, ...t }) => t) : [],
    rooms: ROOMS,
    subjects: SUBJECTS,
    holidays: HOLIDAYS,
    schoolyears: [{ id: 26, name: '2026/2027', startDate: '2026-08-01', endDate: '2027-07-31' }],
    departments: [{ id: 1, name: 'GY', longName: 'Gymnasium' }],
    timeGrid: { days: ['MON', 'TUE', 'WED', 'THU', 'FRI'].map((day) => ({ day, units: TIME_GRID.map(([s, e], i) => ({ label: String(i + 1), startTime: `T${s}`, endTime: `T${e}` })) })) },
    absenceReasons: [], duties: [], eventReasons: [], eventReasonGroups: [], excuseStatuses: [], teachingMethods: [],
  };
}

function lessonsFor(type, id, date) {
  const ls = lessonsOn(date);
  const match = (l) => {
    switch (type) {
      case 'CLASS': return l.klasse.id === id || GRADE_OF[id] === l.klasse.id;
      case 'TEACHER': return l.teacher.id === id || l.orgTeacher?.id === id;
      case 'ROOM': return l.room.id === id || l.orgRoom?.id === id;
      case 'SUBJECT': return l.subject.id === id;
      case 'STUDENT': return l.klasse.id === STUDENTS.find((s) => s.id === id)?.klasseId;
      default: return false;
    }
  };
  return ls.filter(match);
}

function allowed(user, type, id) {
  if (user.seeTeachers) return true;
  if (type === 'CLASS' || type === 'SUBJECT') return true;
  if (type === 'TEACHER' && user.teacherTimetable) return true; // Schule gibt Lehrerpläne frei
  if (type === 'STUDENT') return id === user.elemId || (user.children || []).some((c) => c.id === id);
  return false; // TEACHER, ROOM für Schüler/Eltern gesperrt
}

/**
 * Wie lessonsFor, aber MSS-Klassenpläne zeigen nur die AG (1. Stunde) – und, wie an der Schule des Nutzers,
 * einen anderen Kurs mit gleichem Kürzel (ML1 von 9c) zur selben Zeit, der nicht der eigene ist.
 */
function visibleLessons(user, type, id, date) {
  const ls = lessonsFor(type, id, date);
  if (type === 'CLASS' && (user.mssClassIds || []).includes(id)) {
    return [...ls.filter((l) => l.unit === 0), ...lessonsFor('CLASS', 6, date).filter((l) => l.subject.name === 'ML1')];
  }
  return ls;
}

// ------------------------------------------------------------------ REST-Darstellung

function gridEntry(l, viewType, viewId, { hideTeachers = false, hideClasses = false } = {}) {
  const teacherPos = l.orgTeacher ? { current: entryRes(l.teacher, 'TEACHER', 'ADDED'), removed: entryRes(l.orgTeacher, 'TEACHER', 'REMOVED') } : { current: entryRes(l.teacher, 'TEACHER') };
  const roomPos = l.orgRoom ? { current: entryRes(l.room, 'ROOM', 'ADDED'), removed: entryRes(l.orgRoom, 'ROOM', 'REMOVED') } : { current: entryRes(l.room, 'ROOM') };
  // Wie in der App: Positionen je nach Sicht unterschiedlich belegt
  const cls = { current: entryRes(l.klasse, 'CLASS') };
  const subj = { current: entryRes(l.subject, 'SUBJECT') };
  // Option teacherPlanWithoutClasses: Lehrerpläne ohne Klassen (wie an manchen Schulen)
  const positions = viewType === 'TEACHER' ? (style.teacherPlanWithoutClasses ? [[subj], [roomPos]] : [[cls], [subj], [roomPos]]) : viewType === 'ROOM' ? [[cls], [subj], [teacherPos]]
    : hideTeachers ? (hideClasses ? [[subj], [roomPos]] : [[subj], [roomPos], [cls]]) : [[subj], [teacherPos], [roomPos], [cls]];
  const e = {
    ids: [l.id], duration: { start: `${l.date}T${l.start}`, end: `${l.date}T${l.end}` }, type: 'NORMAL_TEACHING_PERIOD',
    status: l.status === 'CANCELLED' ? 'CANCELLED' : l.status === 'CHANGED' ? 'CHANGED' : 'REGULAR',
    statusDetail: l.orgTeacher ? 'SUBSTITUTED' : null, color: `#${l.subject.backColor}`, layoutStartPosition: 0, layoutWidth: 1000, layoutGroup: 0,
    icons: l.text.lesson ? ['NOTES'] : [], texts: [], lessonText: l.text.lesson || null, substitutionText: l.text.substitution || null, lessonInfo: null,
  };
  positions.forEach((p, i) => { e[`position${i + 1}`] = p; });
  if (l.orgTeacher && viewType === 'TEACHER' && viewId === l.orgTeacher.id) e.status = 'CANCELLED';
  return e;
}

function restDays(user, resourceType, ids, start, end) {
  const days = [];
  for (const id of ids) {
    const o = { CLASS: CLASSES, TEACHER: TEACHERS, ROOM: ROOMS, SUBJECT: SUBJECTS, STUDENT: STUDENTS }[resourceType]?.find((x) => x.id === id);
    for (const date of range(start, end)) {
      const day = { date, resourceType, resource: o ? ref(o, resourceType) : { id }, status: 'REGULAR', gridEntries: [], dayEntries: [], backEntries: [] };
      if (!o) day.status = 'NO_DATA';
      else if (!allowed(user, resourceType, id)) day.status = 'NOT_ALLOWED_FOR_RESOURCE';
      else {
        const hideTeachers = !!user.ownPlanWithoutTeachers && resourceType === 'STUDENT';
        const hideClasses = !!user.ownPlanWithoutClasses && resourceType === 'STUDENT';
        day.gridEntries = visibleLessons(user, resourceType, id, date).map((l) => gridEntry(l, resourceType, id, { hideTeachers, hideClasses }));
        // AG „Band“ mit vielen Klassen anderer Stufen im eigenen Plan (wie beim Nutzer) – lenkt die Klassensuche ab
        if (user.bandWithClasses && resourceType === 'STUDENT' && day.gridEntries.length) {
          const cls = user.bandWithClasses.map((cid) => CLASSES.find((c) => c.id === cid)).filter(Boolean);
          day.gridEntries.push({
            ids: [99000000 + Number(date.replace(/-/g, '').slice(-4))], duration: { start: `${date}T15:15`, end: `${date}T16:00` }, type: 'NORMAL_TEACHING_PERIOD', status: 'REGULAR',
            position1: [{ current: { type: 'SUBJECT', status: 'REGULAR', shortName: 'Band', longName: 'Band', displayName: 'Band' } }],
            position2: [{ current: { type: 'ROOM', status: 'REGULAR', shortName: 'MuN', longName: 'Musik Nord', displayName: 'MuN' } }],
            position3: cls.map((c) => ({ current: { type: 'CLASS', status: 'REGULAR', shortName: c.name, longName: c.longName, displayName: c.name } })),
            texts: [], icons: [],
          });
        }
        if (resourceType === 'TEACHER') {
          for (const s of supervisionsOn(date).filter((x) => x.teacher.id === id)) {
            day.gridEntries.push({ ids: [s.id], duration: { start: `${date}T${s.start}`, end: `${date}T${s.end}` }, type: 'BREAK_SUPERVISION', status: 'REGULAR', name: `Aufsicht ${s.area}`, position1: [{ current: { type: 'INFO', shortName: s.area, longName: s.area, displayName: s.area, status: 'REGULAR' } }], texts: [], icons: [] });
          }
        }
        const hol = HOLIDAYS.find((h) => date >= h.startDate && date <= h.endDate);
        if (hol) day.backEntries.push({ type: 'HOLIDAY', longName: hol.longName, shortName: hol.name, isFullDay: true, duration: { start: `${date}T00:00`, end: `${date}T23:59` }, layoutStartPosition: 0, layoutWidth: 1000 });
      }
      days.push(day);
    }
  }
  return { format: 4, days, errors: [] };
}

// ------------------------------------------------------------------ JSON-RPC-Darstellung

function toPeriod(l) {
  const el = (type, cur, org) => ({ type, id: cur.id, orgId: org ? org.id : 0 });
  return {
    id: l.id, lessonId: l.lessonId, startDateTime: `${l.date}T${l.start}Z`, endDateTime: `${l.date}T${l.end}Z`,
    foreColor: '000000', backColor: l.subject.backColor, innerForeColor: '000000', innerBackColor: 'ffffff',
    text: { lesson: l.text.lesson || '', substitution: l.text.substitution || '', info: '' },
    elements: [el('CLASS', l.klasse), el('TEACHER', l.teacher, l.orgTeacher), el('SUBJECT', l.subject), el('ROOM', l.room, l.orgRoom)],
    can: [], is: [l.status === 'CANCELLED' ? 'CANCELLED' : l.status === 'CHANGED' ? 'IRREGULAR' : 'REGULAR'], homeWorks: [], exam: null, isOnlinePeriod: false, blockHash: 0,
  };
}

// ------------------------------------------------------------------ Server

export function createMock({ log = false, singleResource = false, throttle = false, strictSingle = false, blockSubjects = false, surnamesOnly = false, teacherPlanWithoutClasses = false } = {}) {
  style.surnamesOnly = surnamesOnly;
  style.teacherPlanWithoutClasses = teacherPlanWithoutClasses;
  const tokens = new Map(); // jwt → user
  const registrations = new Map(); // `${periodId}` → { user, start, end }
  const calls = [];
  let subjectDenials = 0;
  // Passwörter je Mock-Instanz (Passwortänderung soll andere Tests nicht beeinflussen)
  const passwords = new Map(Object.entries(USERS).map(([k, u]) => [k, u.password]));

  const rpcError = (id, code, message, data) => ({ id, jsonrpc: '2.0', error: { code, message, ...(data ? { data } : {}) } });

  function checkAuth(auth) {
    if (!auth) return { error: [-8520, 'not authenticated'] };
    if (auth.user === '#anonymous#') return { user: { anonymous: true, seeTeachers: false, elemType: null, elemId: 0, displayName: 'Anonym', klassenIds: [] } };
    const u = USERS[auth.user];
    if (!u) return { error: [-8504, 'invalid user name and/or password'] };
    if (Math.abs(Date.now() - auth.clientTime) > 10 * 60_000) return { error: [-8524, 'invalid client time', { serverTime: Date.now() }] };
    const ok = [-1, 0, 1].some((w) => totp(u.secret, auth.clientTime + w * 30_000) === Number(auth.otp));
    if (!ok) return { error: [-8504, 'invalid user name and/or password'] };
    return { user: { ...u, name: auth.user } };
  }

  function handleRpc(method, p, id) {
    if (method === 'getAppInfo') return { mobileApiVersion: '1.2', wuMobileApiVersion: 7, wuVersion: '2026.10' };
    if (method === 'getAppSharedSecret') {
      const u = USERS[p.userName];
      if (!u || passwords.get(p.userName) !== p.password) return rpcError(id, -8504, 'invalid user name and/or password');
      if (u.twoFactor && p.token !== u.twoFactor) return rpcError(id, -8530, 'two factor authentication token required');
      return u.secret;
    }
    const a = checkAuth(p.auth);
    if (a.error) return rpcError(id, ...a.error);
    const user = a.user;
    switch (method) {
      case 'getAuthToken': {
        const jwt = `eyJhbGciOiJub25lIn0.${Buffer.from(JSON.stringify({ sub: user.name, exp: Math.floor(Date.now() / 1000) + 900 })).toString('base64url')}.${randomBytes(8).toString('hex')}`;
        tokens.set(jwt, user);
        return { token: jwt };
      }
      case 'getUserData2017':
        return {
          masterData: masterData(user),
          userData: { elemType: user.elemType, elemId: user.elemId, displayName: user.displayName, schoolName: 'Demo-Gymnasium', departmentId: 1, klassenIds: user.klassenIds || [], children: user.children || [], rights: ['R_PARENTSDAY'] },
          settings: { showCalendarDetails: true },
        };
      case 'getTimetable2017': {
        if (!allowed(user, p.type, p.id) && !(user.elemType === p.type && user.elemId === p.id)) return rpcError(id, -8509, 'no right for timetable');
        const periods = range(p.startDate, p.endDate).flatMap((d) => visibleLessons(user, p.type, p.id, d)).map(toPeriod);
        return { masterData: masterData(user), timetable: { displayableStartDate: p.startDate, displayableEndDate: p.endDate, periods } };
      }
      case 'getAvailableRooms2017': {
        const date = p.startDateTime.slice(0, 10);
        const from = p.startDateTime.slice(11, 16);
        const to = p.endDateTime.slice(11, 16);
        const busy = new Set(lessonsOn(date).filter((l) => l.status !== 'CANCELLED' && l.start < to && l.end > from).map((l) => l.room.id));
        return { roomIds: ROOMS.filter((r) => !busy.has(r.id)).map((r) => r.id) };
      }
      case 'getPeriodData2017': {
        const dataByTTId = {};
        for (const tt of p.ttIds) dataByTTId[tt] = { ttId: tt, text: { lesson: '', substitution: '', info: '' }, topic: { text: 'Kapitel 3: Übungen', periodId: tt }, homeWorks: [{ id: tt, text: 'S. 42 Nr. 1–3', startDate: '2026-11-02', endDate: '2026-11-04', completed: false }], studentIds: [], can: [] };
        return { dataByTTId, referencedStudents: [] };
      }
      case 'getMessagesOfDay2017':
        return { messages: [{ id: 1, subject: 'Willkommen', body: 'Dies ist die Demo-Schule. Alle Daten sind erfunden.', attachments: [] }] };
      case 'getExams2017': {
        // Klassenarbeit jeden Mittwoch in der 3. Stunde der Klasse (bzw. der Klasse des Schülers)
        const klasse = p.type === 'CLASS' ? p.id : p.type === 'STUDENT' ? STUDENTS.find((x) => x.id === p.id)?.klasseId : null;
        const exams = [];
        for (const date of range(p.startDate, p.endDate)) {
          if (new Date(`${date}T12:00:00Z`).getUTCDay() !== 3) continue;
          const l = lessonsOn(date).find((x) => x.klasse.id === klasse && x.unit === 2);
          if (!l) continue;
          exams.push({ id: l.id, examType: 'Klassenarbeit/SÜ', name: 'Klausur', text: 'Kapitel 1–3', subjectId: l.subject.id,
            startDateTime: `${date}T${l.start}`, endDateTime: `${date}T${l.end}`, teacherIds: [l.teacher.id], roomIds: [l.room.id], classIds: [klasse] });
        }
        return { exams, id: p.id, type: p.type };
      }
      default:
        return rpcError(id, -32601, 'Method not found');
    }
  }

  function filterDto(user, resourceType) {
    const dto = { resourceType, classes: [], teachers: [], rooms: [], subjects: [], students: [], resources: [] };
    if (resourceType === 'CLASS') dto.classes = CLASSES.map((c) => ({ class: ref(c, 'CLASS'), classTeacher1: ref(TEACHERS[c.id % TEACHERS.length], 'TEACHER') }));
    if (resourceType === 'SUBJECT') dto.subjects = SUBJECTS.map((s) => ({ subject: ref(s, 'SUBJECT'), departments: (s.departments || []).map((n, i) => ({ id: 900 + i, shortName: n, longName: n, displayName: n })) }));
    if (resourceType === 'TEACHER' && (user.seeTeachers || user.teacherFilter)) dto.teachers = TEACHERS.map((t) => ({ teacher: ref(t, 'TEACHER'), departments: [] }));
    if (resourceType === 'ROOM' && user.seeTeachers) dto.rooms = ROOMS.map((r) => ({ room: ref(r, 'ROOM'), capacity: 30 }));
    if (resourceType === 'STUDENT') dto.students = STUDENTS.filter((s) => allowed(user, 'STUDENT', s.id)).map((s) => ({ student: { id: s.id, shortName: s.lastName, longName: `${s.firstName} ${s.lastName}`, displayName: `${s.lastName}, ${s.firstName}` }, classes: [] }));
    return dto;
  }

  function handleRest(path, q, user, method = 'GET', body = null) {
    // PUT view/v1/profile/password { currentPassword, newPassword }
    if (path === 'view/v1/profile/password') {
      if (method !== 'PUT') return { status: 405, data: { errorMessage: 'Method not allowed' } };
      if (!user.name) return { status: 403, data: { errorMessage: 'Passwortänderung nicht erlaubt', type: 'PASSWORD_CHANGE_NOT_ALLOWED' } };
      if (passwords.get(user.name) !== body?.currentPassword) return { status: 400, data: { errorMessage: 'Das aktuelle Passwort ist falsch.' } };
      if (!body?.newPassword || body.newPassword.length < 6) return { status: 400, data: { errorMessage: 'Das neue Passwort ist zu kurz.' } };
      passwords.set(user.name, body.newPassword);
      return { status: 204, data: null };
    }
    if (user.noSubjectPlans && path === 'view/v1/timetable/entries' && q.get('resourceType') === 'SUBJECT') {
      subjectDenials++;
      return { status: 403, data: { errorMessage: 'No sufficient rights to access Timetable Data.' } };
    }
    // Server, der bei vielen Anfragen bremst: Klassen- und Fachpläne per REST mit 429 ablehnen
    if (path === 'view/v1/timetable/entries' && ((throttle && ['CLASS', 'SUBJECT'].includes(q.get('resourceType'))) || (blockSubjects && q.get('resourceType') === 'SUBJECT'))) {
      return { status: 429, data: { errorMessage: 'Too many requests' } };
    }
    switch (path) {
      // view/v2/home: Kacheln und Links der Schule
      case 'view/v2/home':
        // Wie bei echten Schulen: ohne ?school= (Interceptor der App) kennt der Server die Links nicht
        if (q.get('school') !== SCHOOL) return { schoolName: '', isEmailUpdateRequired: false, sections: [], integrationsSection: [] };
        return {
          schoolName: 'Demo-Gymnasium',
          isEmailUpdateRequired: false,
          sections: [{ cells: [{ type: 'MY_EVENTS', badge: null }] }],
          integrationsSection: [
            { id: null, appId: null, name: 'Klassengeld', iconName: 'pa-klassengeld-logo', url: '/WebUntis/klassengeld/app', type: 'WEB', hideBrowserControls: false, reloadDetailsOnResume: true },
            { id: null, appId: null, name: 'Schulhomepage', iconName: null, url: 'https://www.example.org', type: 'WEB', hideBrowserControls: false, reloadDetailsOnResume: false },
            { id: 13, appId: 'com.example.android', name: 'Mensa-App', iconName: null, url: null, type: 'APP', hideBrowserControls: false, reloadDetailsOnResume: false },
          ],
        };
      case 'view/v1/timetable/menu': {
        const avail = user.seeTeachers ? ['CLASS', 'TEACHER', 'ROOM', 'SUBJECT', 'STUDENT'] : ['CLASS', 'SUBJECT', 'STUDENT'];
        const meType = user.elemType === 'PARENT' ? null : user.elemType;
        return {
          availableTimetables: avail,
          myTimetable: meType ? { type: meType, resource: { id: user.elemId, displayName: user.displayName } } : null,
          dependents: (user.children || []).map((c) => ({ type: 'STUDENT', resource: { id: c.id, displayName: `${c.lastName}, ${c.firstName}`, shortName: c.lastName } })),
        };
      }
      case 'view/v1/timetable/filter':
        return filterDto(user, q.get('resourceType'));
      case 'view/v1/timetable/entries': {
        let ids = q.getAll('resources').flatMap((x) => x.split(',')).map(Number).filter(Boolean);
        // Server wie an der Schule des Nutzers: mehrere Pläne je Anfrage werden abgelehnt
        if (strictSingle && ids.length > 1) return { status: 400, data: { errorMessage: 'Exactly one resource required' } };
        if (singleResource) ids = ids.slice(0, 1); // Server, der nur eine ID je Anfrage auswertet
        const r = restDays(user, q.get('resourceType'), ids, q.get('start'), q.get('end'));
        if (singleResource) for (const d of r.days) delete d.resource; // und keine Zuordnung liefert
        return r;
      }
      case 'view/v1/timetable/grid':
        return { firstDayOfWeek: 'MO', formatDefinitions: [{ id: 4, name: 'Standard', timeGridDays: ['MO', 'TU', 'WE', 'TH', 'FR'], timeGridSlots: TIME_GRID.map(([s, e], i) => ({ name: String(i + 1), number: i + 1, duration: { start: s, end: e } })) }] };
      case 'view/v2/timetable/availableRooms': {
        const st = q.get('startDateTime');
        const en = q.get('endDateTime');
        const date = st.slice(0, 10);
        const busy = new Set(lessonsOn(date).filter((l) => l.status !== 'CANCELLED' && l.start < en.slice(11, 16) && l.end > st.slice(11, 16)).map((l) => l.room.id));
        return ROOMS.filter((r) => !busy.has(r.id)).map((r) => ({ id: r.id, name: r.name, longName: r.longName, displayName: r.longName }));
      }
      case 'view/v1/timetable/search': {
        const s = (q.get('q') || '').toLowerCase();
        const res = [...CLASSES.map((c) => ({ type: 'CLASS', resource: ref(c, 'CLASS') })), ...(user.seeTeachers ? TEACHERS.map((t) => ({ type: 'TEACHER', resource: ref(t, 'TEACHER') })) : [])]
          .filter((r) => [r.resource.shortName, r.resource.longName].some((x) => x.toLowerCase().includes(s)));
        return { numPartialMatches: res.length, results: res };
      }
      default:
        return undefined;
    }
  }

  const handler = async function handler(req, res) {
    const url = new URL(req.url, 'http://localhost');
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const raw = Buffer.concat(chunks).toString('utf8');
    const json = (status, data) => {
      res.writeHead(status, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(data));
    };
    calls.push(`${req.method} ${url.pathname}${url.search}`);
    if (log) console.log(req.method, url.pathname + url.search);

    // Nur für die Tests der App: Wahrheit der Demo-Daten und Zähler
    if (url.pathname === '/__test/lessons') return json(200, lessonsOn(url.searchParams.get('date') || ''));
    if (url.pathname === '/__test/stats') return json(200, { subjectDenials, calls: calls.length });

    if (url.pathname === '/schoolquery2') {
      const body = JSON.parse(raw || '{}');
      const term = (body.params?.[0]?.search || '').toLowerCase();
      const host = req.headers.host;
      const schools = ['demo gymnasium', 'demo-gymnasium musterstadt'].some((n) => n.includes(term) || term.includes('demo'))
        ? [{ server: `http://${host}`, displayName: 'Demo-Gymnasium', loginName: SCHOOL, address: 'Musterstraße 1, 12345 Musterstadt', tenantId: '4711', useMobileServiceUrlAndroid: false }]
        : [];
      return json(200, { id: body.id, jsonrpc: '2.0', result: { schools } });
    }

    // Anmeldelink der Plattform-Links (Klassengeld): setzt ein Sitzungs-Cookie und leitet weiter
    if (url.pathname === '/WebUntis/api/sso/mobile-auth') {
      const target = url.searchParams.get('redirect_uri') || '/';
      if (!tokens.get(url.searchParams.get('jwt') || '')) return json(401, { errorMessage: 'Unauthorized' });
      res.writeHead(302, { Location: new URL(target, `http://${req.headers.host}`).toString(), 'Set-Cookie': 'KG_SESSION=demo; Path=/; HttpOnly' });
      return res.end();
    }
    if (url.pathname === '/WebUntis/klassengeld/app') {
      const ok = /KG_SESSION=demo/.test(req.headers.cookie || '');
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      return res.end(`<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><title>Klassengeld</title>
<body style="font-family:-apple-system;padding:16px"><h1>Klassengeld</h1><p>${ok ? 'Angemeldet als Lina Beispiel' : 'Nicht angemeldet'}</p>
<p>Kontostand: 12,50 €</p><p><a href="https://www.example.org" target="_blank">Externer Link</a></p>
<h2>Buchungen</h2>${Array.from({ length: 40 }, (_, i) => `<p>${i + 1}. Buchung – Ausflug, Kopiergeld … ${(i % 7) + 1},00 €</p>`).join('')}</body>`);
    }

    if (url.pathname === '/WebUntis/jsonrpc_intern.do') {
      if (url.searchParams.get('school') !== SCHOOL) return json(200, rpcError('x', -8500, 'invalid schoolname'));
      const body = JSON.parse(raw || '{}');
      const r = handleRpc(body.method, body.params?.[0] || {}, body.id);
      if (r && r.error && r.jsonrpc) return json(200, r);
      return json(200, { id: body.id, jsonrpc: '2.0', result: r });
    }

    if (url.pathname.startsWith('/WebUntis/api/rest/')) {
      const auth = (req.headers.authorization || '').replace(/^Bearer /, '');
      const user = tokens.get(auth);
      if (!user) return json(401, { errorMessage: 'Unauthorized' });
      let body = null;
      try { body = raw ? JSON.parse(raw) : null; } catch { body = null; }
      const r = handleRest(url.pathname.slice('/WebUntis/api/rest/'.length), url.searchParams, user, req.method, body);
      if (r === undefined) return json(404, { errorMessage: 'Not found' });
      if (r && typeof r.status === 'number' && 'data' in r) {
        if (r.data === null) { res.writeHead(r.status); return res.end(); }
        return json(r.status, r.data);
      }
      return json(200, r);
    }
    json(404, { error: 'not found' });
  };
  handler.stats = () => ({ subjectDenials, calls: calls.length });
  return handler;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  // MOCK_PORT=0 wählt einen freien Port; MOCK_OPTIONS z. B. "strictSingle,blockSubjects"
  const port = Number(process.env.MOCK_PORT ?? 4100);
  const opts = Object.fromEntries((process.env.MOCK_OPTIONS || '').split(',').filter(Boolean).map((k) => [k.trim(), true]));
  const quiet = process.env.MOCK_QUIET === '1';
  const server = createServer(createMock({ log: !quiet, ...opts }));
  server.listen(port, '127.0.0.1', () => console.log(`Mock-WebUntis auf http://127.0.0.1:${server.address().port} (Schule: ${SCHOOL})`));
}
