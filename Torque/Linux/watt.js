// Watt, der Funker. Eigene Figur. Zwei Farben: Tusche (ink) und Papier (pap), dazu ein Halbton.
function watt(o = {}) {
  const p = Object.assign({ ink: "#120b04", pap: "#ffc477", mid: "#d98a35", eye: 0, brow: 0, mouth: "flat", arm: "mug", lid: .5, look: 0, bg: "none", tap: 0 }, o);
  const L = (d, w = 6, x = "") => `<path d="${d}" fill="none" stroke="${p.ink}" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round" ${x}/>`;
  const F = (d, f, w = 6) => `<path d="${d}" fill="${f}" stroke="${p.ink}" stroke-width="${w}" stroke-linejoin="round" stroke-linecap="round"/>`;
  const eye = (x, y, rx, lid) => {
    const ry = 12, top = y - ry + lid * ry * 2;
    return `<g><clipPath id="e${x}"><ellipse cx="${x}" cy="${y}" rx="${rx}" ry="${ry}"/></clipPath><ellipse cx="${x}" cy="${y}" rx="${rx}" ry="${ry}" fill="#fff4e2"/><g clip-path="url(#e${x})"><circle cx="${x + 2 + p.look * 5}" cy="${y + 3}" r="5.5" fill="${p.ink}"/><rect x="${x - 20}" y="${y - 20}" width="40" height="${Math.max(0, top - y + 20)}" fill="${p.pap}"/></g>` +
      L(`M${x - rx - 2} ${top + 1}Q${x} ${top - 5} ${x + rx + 3} ${top}`, 5) + L(`M${x - rx + 3} ${y + ry}Q${x} ${y + ry + 4} ${x + rx - 3} ${y + ry - 1}`, 2.5) + `</g>`;
  };
  const mouths = {
    flat: L("M196 283Q218 289 244 279", 5) + L("M244 279Q250 275 251 270", 3.5),
    smirk: L("M194 286Q222 294 246 274", 5) + L("M246 274Q253 270 251 262", 4),
    talk: F("M200 280Q222 276 244 278Q242 298 222 300Q204 298 200 280Z", p.ink, 4) + `<path d="M206 293Q222 286 238 292Q232 299 222 299Q211 299 206 293Z" fill="${p.mid}"/>`,
    o: F("M212 282Q224 276 234 283Q236 297 223 299Q210 297 212 282Z", p.ink, 4)
  };
  const b = p.brow;
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 520" width="400" height="520">
  <defs><pattern id="dots" width="9" height="9" patternUnits="userSpaceOnUse" patternTransform="rotate(35)"><circle cx="3" cy="3" r="2.3" fill="${p.ink}"/></pattern></defs>
  ${p.bg === "none" ? "" : `<rect width="400" height="520" fill="${p.bg}"/>`}
  <filter id="halo" x="-10%" y="-10%" width="120%" height="120%"><feMorphology in="SourceAlpha" operator="dilate" radius="5" result="d"/><feFlood flood-color="${p.halo || p.pap}"/><feComposite in2="d" operator="in" result="h"/><feMerge><feMergeNode in="h"/><feMergeNode in="SourceGraphic"/></feMerge></filter><g filter="url(#halo)">
  ${/* Körper */""}
  ${F("M66 520C64 446 78 392 118 366C142 352 164 346 176 334L246 332C258 346 286 352 306 368C338 394 346 448 344 520Z", p.pap)}
  ${/* Strickweste mit V-Ausschnitt */""}
  ${F("M112 372C126 362 146 354 160 348L210 442L256 346C272 352 288 358 300 366C312 410 314 470 312 520L98 520C96 466 100 412 112 372Z", p.mid)}
  <path d="M112 372C100 412 96 466 98 520L150 520C138 470 132 410 140 358Z" fill="url(#dots)" opacity=".55"/>
  ${[0, 1, 2].map(i => L(`M${170 + i * 0} ${468 + i * 18}l10 8l10 -8l10 8l10 -8l10 8l10 -8l10 8l10 -8`, 3)).join("")}
  ${/* Hals und Kragen */""}
  ${F("M178 286L174 340Q208 366 246 338L244 286Z", p.pap)}
  <path d="M178 300Q210 326 244 302L245 322Q212 344 176 324Z" fill="url(#dots)" opacity=".7"/>
  ${F("M174 330L150 346L186 392L210 362Z", "#fff0d8")}${F("M246 328L268 344L236 390L210 362Z", "#fff0d8")}
  ${F("M210 362L198 380L206 392L196 448L212 466L226 446L216 392L224 380Z", p.ink, 4)}
  ${/* Haare hinten */""}
  ${F("M140 176C128 128 158 84 212 82C262 80 284 112 276 160L262 168L258 134L150 142L150 182Z", p.ink)}
  ${/* Gesicht */""}
  ${F("M148 152C143 204 150 258 172 292C186 313 220 319 240 302C262 280 272 222 268 150C266 118 240 108 206 108C170 108 150 122 148 152Z", p.pap)}
  <path d="M148 160C143 210 152 262 174 294C184 308 200 313 212 313C186 288 170 240 172 176Z" fill="url(#dots)" opacity=".5"/>
  ${/* Haartolle, streng nach hinten */""}
  ${F("M144 158C140 112 172 82 216 80C258 78 284 104 274 150C268 134 256 126 238 124C214 122 196 130 176 128C164 128 154 138 150 160Z", p.ink)}
  <path d="M168 108C186 94 214 90 238 96M182 116C198 106 222 104 246 110" stroke="${p.mid}" stroke-width="4" fill="none" stroke-linecap="round"/>
  ${eye(188, 194, 15, p.lid)}${eye(246, 192, 12, p.lid)}
  ${/* Brauen: eine bleibt immer skeptisch */""}
  ${L(`M166 ${170 + b * 3}Q184 ${160 + b * 5} 206 ${170 + b * 2}`, 9)}
  ${L(`M230 ${164 - b * 13}Q246 ${150 - b * 17} 264 ${163 - b * 9}`, 9)}
  ${/* Nase */""}
  ${F("M216 184C222 206 246 224 246 240C245 254 224 256 212 248", p.pap)}${L("M214 247Q208 243 210 236", 4)}
  ${/* Schnurrbart */""}
  ${F("M186 270C196 256 214 254 228 260C240 253 256 256 264 268C250 272 240 270 229 268C216 274 200 274 186 270Z", p.ink, 3)}
  ${mouths[p.mouth]}
  ${L("M206 306Q216 310 228 305", 3)}
  ${/* Kopfhörer */""}
  ${L("M144 190C128 112 156 60 212 58C264 56 292 92 284 168", 17)}
  <path d="M144 186C130 112 160 63 212 62C260 61 286 92 280 160" stroke="${p.mid}" stroke-width="6" fill="none"/>
  ${F("M124 176C112 178 106 192 107 208C108 226 116 240 130 240L156 238C162 238 164 232 163 222L160 184C159 176 154 173 146 174Z", p.ink)}
  <path d="M122 190C117 198 118 220 126 228L142 226L138 188Z" fill="${p.mid}"/>
  ${F("M276 166L288 168C294 174 295 206 288 216L274 214Z", p.ink)}
  ${/* Bleistift hinterm Ohr */""}
  <g transform="rotate(-24 150 160)"><rect x="104" y="150" width="62" height="10" rx="2" fill="${p.pap}" stroke="${p.ink}" stroke-width="4"/><path d="M104 150L90 155L104 160Z" fill="${p.ink}"/></g>
  ${/* Arm */""}
  ${p.arm === "mug" ? `
   ${F("M344 520C350 474 346 430 322 392C312 378 296 384 298 402C304 440 298 480 290 520Z", "#fff0d8")}
   ${F("M300 520C292 486 288 452 296 424L336 428C340 460 340 492 340 520Z", "#fff0d8")}
   ${F("M292 430L342 434L342 450L290 446Z", p.pap, 5)}
   ${F("M300 432C294 410 296 392 304 378L338 380C344 396 344 416 338 436Z", p.pap)}
   ${F("M286 322L350 324L344 394Q318 404 292 392Z", "#fff0d8")}
   <path d="M286 322Q318 334 350 324Q318 314 286 322Z" fill="${p.ink}" stroke="${p.ink}" stroke-width="5"/>
   ${L("M350 338Q374 340 370 362Q366 380 346 376", 8)}
   ${[0, 1, 2, 3].map(i => F(`M296 ${350 + i * 13}Q316 ${344 + i * 13} 334 ${350 + i * 13}Q338 ${357 + i * 13} 332 ${362 + i * 13}Q314 ${358 + i * 13} 297 ${362 + i * 13}Q291 ${357 + i * 13} 296 ${350 + i * 13}Z`, p.pap, 4)).join("")}
   ${!p.steam ? "" : L("M306 306q-8 -12 0 -24t0 -24", 4, `opacity=".55"`) + L("M328 302q-8 -12 0 -24t0 -24", 4, `opacity=".55"`)}` : ""}
  ${p.arm === "key" ? `
   ${F("M60 520L352 520L352 490L60 490Z", p.ink)}
   ${F("M230 486L330 486L326 470L236 470Z", p.mid)}
   <g transform="rotate(${p.tap * 5} 250 462)">${L("M246 460L322 456", 9)}<ellipse cx="318" cy="448" rx="17" ry="9" fill="${p.ink}"/></g>
   ${F("M344 450C352 420 342 392 322 380C306 382 298 396 304 416L300 432C292 432 286 440 296 446L344 456Z", p.pap)}
   ${L("M304 436L330 438M306 426L334 428", 3.5)}
   ${F("M352 520C362 470 356 420 324 386L300 412C318 440 322 478 312 520Z", "#fff0d8")}` : ""}
  ${p.arm === "point" ? `
   ${F("M340 520C352 474 346 432 322 396L292 414C304 446 304 482 296 520Z", "#fff0d8")}
   ${F("M286 412L326 392L318 376L280 396Z", p.pap, 5)}
   ${F("M284 398C276 380 278 362 290 350L294 304C295 294 309 294 310 304L311 346C324 348 332 358 330 372L318 388Z", p.pap)}
   ${L("M311 346C304 350 300 356 301 364M322 352C316 356 313 361 314 368", 3.5)}` : ""}
  </g></svg>`;
}

