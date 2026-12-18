// Offensive-name filter. Sources/psyFlow/Sharing/NameFilter.swift is a line-for-line mirror;
// both read the same generated lists and are tested against community/worker/name-cases.json.
//
// A name is normalized several ways (look-alike letters, accents, case, leetspeak with 1 as
// i and as l, separators dropped, digits kept), then:
//   substring terms (slurs, hate terms, strongest profanity) block anywhere in the name,
//     after known false positives from the allowlist are cut out;
//   word terms (short slurs, the LDNOOBW list) block only as a whole word of the name, a run
//     of up to three words, or the whole name;
//   whole terms (reserved words) block only as the whole name;
//   most word-list slurs also block fused with common words ("big" + slur), via common-words.txt;
//   "88" blocks only next to a hate term from hate-88-context.txt.
// Repeated letters are tolerated: a term matches when each of its letters appears at least
// as many times in a row ("fuuuck" matches "fuck", "nigeria" doesn't match a double-g term).

import { NAME_FILTER as F } from './blocklist.gen.mjs';

// Capital look-alikes, mapped before lowercasing so case is kept for splitting camelCase.
const UPPER = {
  'А': 'A', 'В': 'B', 'Е': 'E', 'К': 'K', 'М': 'M', 'Н': 'H', 'О': 'O', 'Р': 'P', 'С': 'C', 'Т': 'T',
  'Х': 'X', 'У': 'Y', 'Ѕ': 'S', 'І': 'I', 'Ј': 'J', 'Ԁ': 'D', 'Ӏ': 'I',
  'Α': 'A', 'Β': 'B', 'Ε': 'E', 'Ζ': 'Z', 'Η': 'H', 'Ι': 'I', 'Κ': 'K', 'Μ': 'M', 'Ν': 'N', 'Ο': 'O',
  'Ρ': 'P', 'Τ': 'T', 'Υ': 'Y', 'Χ': 'X',
};
// Lowercase look-alikes and letters NFKD leaves alone.
const LOWER = {
  'а': 'a', 'в': 'b', 'е': 'e', 'к': 'k', 'м': 'm', 'н': 'h', 'о': 'o', 'р': 'p', 'с': 'c', 'т': 't',
  'у': 'y', 'х': 'x', 'ѕ': 's', 'і': 'i', 'ј': 'j', 'һ': 'h', 'ԁ': 'd', 'ӏ': 'l', 'ԛ': 'q', 'ԝ': 'w',
  'ү': 'y', 'ɡ': 'g', 'ɑ': 'a',
  'α': 'a', 'β': 'b', 'γ': 'y', 'ε': 'e', 'η': 'n', 'ι': 'i', 'κ': 'k', 'ν': 'v', 'ο': 'o', 'ρ': 'p',
  'τ': 't', 'υ': 'u', 'χ': 'x', 'ω': 'w',
  'ı': 'i', 'ł': 'l', 'ø': 'o', 'đ': 'd', 'ß': 'ss', 'æ': 'ae', 'œ': 'oe',
};
const LEET = { '0': 'o', '3': 'e', '4': 'a', '5': 's', '7': 't', '8': 'b', '@': 'a', '$': 's', '!': 'i' };

const isUpper = (c) => /\p{Lu}/u.test(c);
const isLower = (c) => /\p{Ll}/u.test(c);
const isDigit = (c) => /\p{Nd}/u.test(c);
const isWordChar = (c) => /[\p{L}\p{N}@$!]/u.test(c);

function mapChars(s, table) {
  let out = '';
  for (const c of s) out += table[c] ?? c;
  return out;
}

function stripMarks(s) {
  return s.normalize('NFKD').replace(/\p{M}/gu, '');
}

function fold(s) {
  return mapChars(s.toLowerCase(), LOWER);
}

function leet(s, one) {
  let out = '';
  for (const c of s) out += c === '1' ? one : (LEET[c] ?? c);
  return out;
}

const lettersOnly = (s) => s.replace(/[^a-z]/g, '');
const alnumOnly = (s) => s.replace(/[^a-z0-9]/g, '');

/** Splits on separators and camelCase: "xXBigFag-1" -> ["x", "X", "Big", "Fag", "1"]. */
export function splitWords(s) {
  const words = [];
  let cur = [];
  const chars = [...s];
  for (let i = 0; i < chars.length; i++) {
    const c = chars[i];
    if (!isWordChar(c)) {
      if (cur.length) words.push(cur.join(''));
      cur = [];
      continue;
    }
    const prev = cur.length ? cur[cur.length - 1] : null;
    const next = i + 1 < chars.length ? chars[i + 1] : null;
    const boundary = prev !== null && isUpper(c) && (
      isLower(prev) || isDigit(prev) || (isUpper(prev) && next !== null && isLower(next))
    );
    if (boundary) {
      words.push(cur.join(''));
      cur = [];
    }
    cur.push(c);
  }
  if (cur.length) words.push(cur.join(''));
  return words;
}

/** Splits on separators only, ignoring case: "aDMiN-Sam" -> ["aDMiN", "Sam"]. */
export function splitParts(s) {
  return s.split(/[^\p{L}\p{N}@$!]+/u).filter(Boolean);
}

function runs(s) {
  const out = [];
  for (const c of s) {
    const last = out[out.length - 1];
    if (last && last[0] === c) last[1]++;
    else out.push([c, 1]);
  }
  return out;
}

function sameRuns(a, b, at) {
  for (let k = 0; k < b.length; k++) {
    const x = a[at + k];
    if (x[0] !== b[k][0] || x[1] < b[k][1]) return false;
  }
  return true;
}

function matchesWhole(text, termRuns) {
  const r = runs(text);
  return r.length === termRuns.length && sameRuns(r, termRuns, 0);
}

function contains(text, termRuns) {
  const r = runs(text);
  for (let i = 0; i + termRuns.length <= r.length; i++) {
    if (sameRuns(r, termRuns, i)) return true;
  }
  return false;
}

function compile(list) {
  return list.map(runs);
}

const T = {
  substring: compile(F.substring),
  substringDigits: compile(F.substringDigits),
  word: compile(F.word),
  wordDigits: compile(F.wordDigits),
  whole: compile(F.whole),
};
// Exempt from the word check. Only F.allow is also cut out before the substring check.
const ALLOW = new Set([...F.allow, ...F.allowWords]);
const COMMON = new Set(F.common.split(' '));
const FUSED_ALLOW = new Set(F.fusedAllow);

/** "" or one or two common words of 3+ letters each. */
function isCommonWords(s) {
  if (!s) return true;
  if (COMMON.has(s)) return true;
  for (let i = 3; i <= s.length - 3; i++) if (COMMON.has(s.slice(0, i)) && COMMON.has(s.slice(i))) return true;
  return false;
}

/** A fused-check slur with only common words around it: "bigXXX", "XXXboy". Not "raccoon". */
function fusedHit(joined) {
  if (FUSED_ALLOW.has(joined)) return false;
  for (const t of F.fused) {
    for (let i = joined.indexOf(t); i !== -1; i = joined.indexOf(t, i + 1)) {
      const before = joined.slice(0, i);
      const after = joined.slice(i + t.length);
      if ((before || after) && isCommonWords(before) && isCommonWords(after)) return true;
    }
  }
  return false;
}

// Longest first, so "skillthe" is cut before "skill".
const ALLOW_CUT = [...F.allow].sort((a, b) => b.length - a.length);

function cutAllowed(s) {
  let out = s;
  for (const w of ALLOW_CUT) out = out.split(w).join('|');
  return out.split('|').filter(Boolean);
}

function windows(words) {
  const out = [];
  for (let i = 0; i < words.length; i++) {
    for (let n = 1; n <= 3 && i + n <= words.length; n++) out.push(words.slice(i, i + n).join(''));
  }
  return out;
}

/** True if the name contains anything on the lists. Says nothing about which term matched. */
export function isOffensiveName(raw) {
  const base = mapChars(stripMarks(raw), UPPER);
  const words = splitWords(base);
  const parts = splitParts(base); // so scrambled capitals can't break a word apart
  const folded = fold(base);
  const digits = alnumOnly(folded);

  for (const one of ['i', 'l']) {
    const joined = lettersOnly(leet(folded, one));
    if (!joined && !digits) continue;

    const pieces = cutAllowed(joined);
    for (const t of T.substring) if (pieces.some((p) => contains(p, t))) return true;

    const ws = words.map((w) => lettersOnly(leet(fold(w), one))).filter(Boolean);
    const ps = parts.map((w) => lettersOnly(leet(fold(w), one))).filter(Boolean);
    const candidates = [...windows(ws), ...windows(ps)].filter((c) => !ALLOW.has(c));
    if (!ALLOW.has(joined)) candidates.push(joined);
    for (const t of T.word) if (candidates.some((c) => matchesWhole(c, t))) return true;
    for (const t of T.whole) if (matchesWhole(joined, t)) return true;
    if (fusedHit(joined)) return true;

    if (digits.includes('88') && F.context88.some((w) => joined.includes(w))) return true;
  }

  const digitPieces = cutAllowed(digits);
  for (const t of T.substringDigits) if (digitPieces.some((p) => contains(p, t))) return true;
  const digitWords = words.map((w) => alnumOnly(fold(w))).filter(Boolean);
  const digitParts = parts.map((w) => alnumOnly(fold(w))).filter(Boolean);
  const digitCandidates = [...windows(digitWords), ...windows(digitParts), digits];
  for (const t of T.wordDigits) if (digitCandidates.some((c) => matchesWhole(c, t))) return true;

  return false;
}
