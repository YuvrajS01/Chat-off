'use strict'
const $ = id => document.getElementById(id)
const still = matchMedia('(prefers-reduced-motion: reduce)')
const wait = ms => new Promise(r => setTimeout(r, ms))

// ---------------------------------------------------------------- faces
// The same drawings as in the app. See FacePainter in app/lib/ui/play.dart.
const svg = (box, inside) => new DOMParser().parseFromString(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="${box}" aria-hidden="true">${inside}</svg>`, 'image/svg+xml').documentElement
const line = 'fill="none" stroke="currentColor" stroke-width="5.2" stroke-linecap="round" stroke-linejoin="round"'
const poly = (p, c) => `<polygon points="${p}" fill="${c}"/>`
const dot = (x, y, r, c = 'currentColor') => `<circle cx="${x}" cy="${y}" r="${r}" fill="${c}"/>`

function drawing([eyes, mouth, blush, extra]) {
  const gap = eyes == 5 ? 20 : 15, hat = ['party', 'crown', 'bow'].includes(extra)
  const arc = x => `<path ${line} d="M${x - 5.7} -6.8A6 6 0 0 1 ${x + 5.7} -6.8"/>`
  const eye = x => eyes == 1 ? `<ellipse cx="${x}" cy="-7" rx="4" ry="7" fill="currentColor"/>` : eyes == 2 || eyes == 3 && x > 0 ? arc(x) : eyes == 4 ? dot(x, -7, 6.8) + dot(x + 2.2, -9.4, 2.2, 'var(--paper)') : dot(x, -7, 4.6)
  const mouths = [
    `<path ${line} d="M-11.6 12.2Q0 25.8 11.6 12.2"/>`, `<path ${line} d="M-17.6 12.4Q0 31 17.6 12.4"/>`,
    '<path fill="currentColor" d="M-14 10A14 15 0 0 0 14 10Z"/>', `<circle cy="15" r="4.2" ${line}/>`,
    `<path ${line} d="M-7 16Q6 19 12 9"/>`, `<path ${line} d="M-12 13.5A6 5.5 0 0 0 0 13.5A6 5.5 0 0 0 12 13.5"/>`,
  ]
  const wear = {
    none: '', party: poly('-15,-21 0,-50 15,-21', '#e5486d') + dot(-5, -27, 2.2, '#fff') + dot(5.5, -29, 2.2, '#fff') + dot(0, -38, 2, '#fff') + dot(0, -47, 4.5, '#f2b632'),
    crown: poly('-20,-22 -22,-43 -10,-33 0,-48 10,-33 22,-43 20,-22', '#f2b632') + dot(0, -28, 2.7, '#e5486d'),
    bow: poly('0,-32 -19,-44 -19,-22', '#e5486d') + poly('0,-32 19,-44 19,-22', '#e5486d') + dot(0, -33, 5, '#b92c50'),
    glasses: `<g fill="none" stroke="currentColor" stroke-width="3.4"><circle cx="${-gap}" cy="-7" r="11.5"/><circle cx="${gap}" cy="-7" r="11.5"/><path d="M${11.5 - gap} -7H${gap - 11.5}"/></g>`,
  }
  return svg('-50 -50 100 100', `<g transform="translate(0 ${hat ? 8 : 1})">${eye(-gap)}${eye(gap)}${mouths[mouth]}${blush ? dot(-27, 8, 5.5) .replace('/>', ' opacity=".16"/>') + dot(27, 8, 5.5).replace('/>', ' opacity=".16"/>') : ''}${wear[extra]}</g>`)
}
function face(el, look, hue) {
  el.style.setProperty('--h', hue)
  el.replaceChildren(document.importNode(drawing(look), true))
  return el
}
const newFace = (look, hue) => face(Object.assign(document.createElement('span'), { className: 'face' }), look, hue)
const faces = [[[1, 1, 0, 'none'], 22], [[4, 2, 1, 'crown'], 270], [[0, 4, 0, 'glasses'], 210], [[3, 0, 1, 'bow'], 337], [[5, 5, 1, 'none'], 90], [[2, 1, 0, 'party'], 45]]
const ben = [[2, 2, 1, 'party'], 160], startled = [4, 3, 1, 'party']
let mine = 0
const youFace = document.querySelector('.you .face'), benFace = $('ben-face')
face(youFace, ...faces[0]); face(benFace, ...ben)

// ---------------------------------------------------------------- doodles
// The chat background of the app, here so that the glass has something to blur.
{
  const shapes = [
    'M-1-10H1A9 9 0 0 1 1 8H-8A2 2 0 0 1-10 6V-1A9 9 0 0 1-1-10Z', 'M0 9C-14-1-9-12 0-5C9-12 14-1 0 9', 'M0-10 2.7-3.7 9.5-3.1 4.4 1.4 5.9 8.1 0 4.6-5.9 8.1-4.4 1.4-9.5-3.1-2.7-3.7Z',
    'M-12 0Q-8-8-4 0Q0 8 4 0Q8-8 12 0', 'M-6 0A6 6 0 1 0 6 0A6 6 0 1 0-6 0', 'M-11 1 11-9 3 10-1 3ZM-1 3 11-9', 'M-9-5-7 8H4L6-5ZM6-2Q13 0 5 5',
  ]
  const stage = $('stage'), all = svg('0 0 1 1', '')
  all.classList.add('doodles')
  const draw = () => {
    const w = stage.clientWidth, h = stage.clientHeight, step = 74
    all.setAttribute('viewBox', `0 0 ${w} ${h}`)
    let s = ''
    for (let y = 78, r = 0; y < h; y += step, r++) for (let x = r % 2 ? 20 : 56, c = 0; x < w; x += step, c++) {
      const n = (r * 5 + c * 3) % 7
      s += `<path transform="translate(${x} ${y}) rotate(${(r * 47 + c * 31) % 50 - 25})" d="${shapes[n]}"/>`
    }
    all.replaceChildren(...svg('0 0 1 1', s).childNodes)
  }
  stage.prepend(all)
  let was = 0
  new ResizeObserver(() => { if (was != stage.clientWidth) { was = stage.clientWidth; draw() } }).observe(stage)
}

// ---------------------------------------------------------------- the message
const b64 = b => btoa(String.fromCharCode(...new Uint8Array(b)))
const bubble = (tag, words, own) => Object.assign(document.createElement(tag), { className: 'bubble' + (own ? ' mine' : ''), textContent: words })

/** Adds to one side, and lets go of what no longer fits. */
function put(log, el) {
  log.append(el)
  // The rows sit at the bottom, so what is too much sticks out at the top.
  while (log.firstElementChild != el && log.firstElementChild.getBoundingClientRect().top < log.getBoundingClientRect().top) log.firstElementChild.remove()
  if (log.firstElementChild != el && log.firstElementChild.className == 'tick') log.firstElementChild.remove()
  return el
}

/** Locks some words, takes them past the server, and unlocks them there. */
async function carry(words, from, to, own) {
  const key = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']), iv = crypto.getRandomValues(new Uint8Array(12))
  // Padded, so that its length says little.
  const plain = new TextEncoder().encode(words), padded = new Uint8Array(Math.ceil((plain.length + 1) / 48) * 48)
  padded.set(plain)
  const locked = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, padded)

  const stage = $('stage').getBoundingClientRect(), pane = $('pane').getBoundingClientRect(), a = from.getBoundingClientRect()
  const opened = new TextDecoder().decode(await crypto.subtle.decrypt({ name: 'AES-GCM', iv }, key, locked)).replace(/\0+$/, '')
  const there = put(to, bubble('li', opened, own))
  there.classList.add('waiting')
  const z = there.getBoundingClientRect(), fly = bubble('div', words, own)
  fly.classList.add('flying'); fly.setAttribute('aria-hidden', 'true'); fly.style.width = `${a.width}px`
  $('stage').append(fly)
  const at = (x, y) => `translate(${x - stage.left}px, ${y - stage.top}px)`
  const middle = at(pane.left + (pane.width - a.width) / 2, pane.top + (pane.height - a.height) / 2)
  const go = (frames, o) => fly.animate(frames, { fill: 'forwards', ...o, duration: still.matches ? 0 : o.duration }).finished

  await go([{ transform: at(a.left, a.top) }, { transform: middle }], { duration: 800, easing: 'cubic-bezier(.5, 0, .3, 1)' })
  $('cipher').textContent = b64(locked).slice(0, 88)
  $('cipher').classList.add('on')
  $('state').textContent = 'Passing on something it can’t read'
  await wait(1500)
  $('cipher').classList.remove('on')
  await go([{ transform: middle }, { transform: at(z.left, z.top) }], { duration: 700, easing: 'cubic-bezier(.4, 0, .15, 1)' })
  there.classList.remove('waiting')
  fly.remove()
  $('state').textContent = 'Delivered, so deleted here'
}

const replies = ['Ha, only we know that 😄', 'Got it 👍', 'Tell me more', 'I won’t tell anyone. Neither can the server.', 'Deal. I’ll bring snacks 🍕']
let busy = false, said = 0
async function send(words, answer) {
  busy = true
  const you = $('you'), him = $('ben')
  you.querySelector('.tick')?.remove()
  const el = put(you, bubble('li', words, true))
  if (!still.matches) el.animate([{ translate: '0 14px', opacity: 0 }, { translate: '0 0', opacity: 1 }], { duration: 200, easing: 'ease-out' })
  await wait(still.matches ? 0 : 260)
  await carry(words, el, him, true)
  if (el.isConnected) put(you, Object.assign(document.createElement('li'), { className: 'tick', textContent: 'Delivered' }))
  if (answer) {
    await wait(500)
    const dots = Object.assign(document.createElement('li'), { className: 'bubble typing', ariaLabel: 'Ben is typing' })
    dots.append(...[0, 1, 2].map(() => document.createElement('i')))
    put(him, dots)
    await wait(1300)
    dots.remove()
    const back = put(him, bubble('li', answer, false))
    await carry(answer, back, you, false)
  }
  busy = false
}
$('composer').addEventListener('submit', e => {
  e.preventDefault()
  const words = $('say').value.trim()
  if (!words) return $('say').focus()
  if (busy) return
  $('say').value = ''
  send(words, replies[said++ % replies.length])
})
// Shown once by itself, so that nobody has to guess what this is.
document.fonts.ready.then(() => wait(700)).then(() => busy || send('The cabin is ours from Friday 🎉'))
benFace.addEventListener('click', async () => { face(benFace, startled, ben[1]); await wait(700); face(benFace, ...ben) })

// ---------------------------------------------------------------- colours
const colours = { Teal: ['#0f766e', '#2dd4bf'], Blue: ['#2563eb', '#60a5fa'], Violet: ['#7c3aed', '#a78bfa'], Rose: ['#e11d48', '#fb7185'], Orange: ['#c2410c', '#fb923c'], Green: ['#15803d', '#4ade80'], Neutral: ['#404040', '#60a5fa'] }
const dark = matchMedia('(prefers-color-scheme: dark)')
let colour = 'Teal'
const paint = () => {
  const [fill, night] = colours[colour], s = document.documentElement.style
  s.setProperty('--accent', fill)
  s.setProperty('--signal', dark.matches ? night : colour == 'Neutral' ? '#2563eb' : fill)
}
dark.addEventListener('change', paint)
for (const name in colours) {
  const l = document.createElement('label'), i = document.createElement('input'), s = document.createElement('span')
  l.className = 'swatch'; l.title = name
  Object.assign(i, { type: 'radio', name: 'colour', checked: name == colour, ariaLabel: name })
  i.addEventListener('change', () => { colour = name; paint() })
  s.style.setProperty('--c', colours[name][0])
  l.append(i, s); $('swatches').append(l)
}

// ---------------------------------------------------------------- the game
const lines = [[0, 1, 2], [3, 4, 5], [6, 7, 8], [0, 3, 6], [1, 4, 7], [2, 5, 8], [0, 4, 8], [2, 4, 6]]
const board = $('board'), places = ['top left', 'top middle', 'top right', 'middle left', 'centre', 'middle right', 'bottom left', 'bottom middle', 'bottom right']
let cells, turn, round = 0
const won = () => lines.find(([a, b, c]) => cells[a] && cells[a] == cells[b] && cells[a] == cells[c])
const free = () => cells.flatMap((c, i) => c ? [] : [i])
const squares = places.map((p, i) => {
  const b = Object.assign(document.createElement('button'), { type: 'button' })
  b.addEventListener('click', () => { if (turn == 'you' && !cells[i]) { place(i, 'you'); if (turn) reply() } })
  board.append(b)
  return b
})
function label(i) {
  squares[i].ariaLabel = `${places[i]}, ${cells[i] ? cells[i] == 'you' ? 'you' : 'Ben' : 'empty'}`
  squares[i].setAttribute('aria-disabled', String(!!cells[i] || turn != 'you'))
}
function place(i, who) {
  cells[i] = who
  const f = newFace(...(who == 'you' ? faces[mine] : ben))
  f.classList.add('new')
  squares[i].replaceChildren(f)
  const w = won()
  if (w) for (const k of w) squares[k].classList.add('won')
  turn = w || !free().length ? null : who == 'you' ? 'ben' : 'you'
  $('turn').textContent = w ? who == 'you' ? 'You won! 🎉' : 'Ben won. Even Ben is surprised.' : !turn ? 'Nobody won. Again?' : turn == 'you' ? 'Your turn' : 'Ben is thinking'
  squares.forEach((_, k) => label(k))
}
async function reply() {
  const now = round
  await wait(650)
  if (now != round) return
  const finish = who => free().find(i => { cells[i] = who; const w = won(); cells[i] = null; return w })
  const any = free()
  // Sees a win, but now and then misses yours.
  const i = finish('ben') ?? (Math.random() < .6 ? finish('you') : undefined) ?? any[Math.floor(Math.random() * any.length)]
  place(i, 'ben')
}
function restart() {
  round++
  cells = Array(9).fill(null); turn = 'you'
  $('turn').textContent = 'Your turn'
  squares.forEach((b, i) => { b.replaceChildren(); b.classList.remove('won'); label(i) })
}
$('again').addEventListener('click', restart)
$('newface').addEventListener('click', () => {
  mine = (mine + 1) % faces.length
  face(youFace, ...faces[mine])
  cells.forEach((c, i) => c == 'you' && squares[i].replaceChildren(newFace(...faces[mine])))
})
restart()
