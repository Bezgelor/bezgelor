// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/bezgelor_portal"
import topbar from "../vendor/topbar"
import {ToastDismiss} from "./toast"
import {CopyButton, wireCopyButton} from "./copy"
import {Holotable, HolotableDraft, HolotableFile, HolotableCopy, HolotableDrafts, HolotableVideo} from "./holotable"

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {...colocatedHooks, ToastDismiss, CopyButton, Holotable, HolotableDraft, HolotableFile, HolotableCopy, HolotableDrafts, HolotableVideo},
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// Handle file downloads from LiveView
window.addEventListener("phx:download", (event) => {
  const {filename, content, content_type} = event.detail
  const blob = new Blob([content], {type: content_type})
  const url = URL.createObjectURL(blob)
  const a = document.createElement("a")
  a.href = url
  a.download = filename
  document.body.appendChild(a)
  a.click()
  document.body.removeChild(a)
  URL.revokeObjectURL(url)
})

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// ============================================
// GAMING WEBSITE ANIMATIONS
// ============================================

// Smooth scroll for anchor links (not on the public pages, where nothing moves: they jump)
const initSmoothScroll = () => {
  document.querySelectorAll('a[href^="#"]').forEach(anchor => {
    anchor.addEventListener('click', function(e) {
      const targetId = this.getAttribute('href')
      if (targetId === '#' || this.hasAttribute('data-menu-open') || this.closest('.site')) return

      const target = document.querySelector(targetId)
      if (target) {
        e.preventDefault()
        target.scrollIntoView({
          behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth',
          block: 'start'
        })
      }
    })
  })
}

// Counter animation for stats
const initCounterAnimation = () => {
  const counters = document.querySelectorAll('[data-counter]')
  if (counters.length === 0) return

  const animateCounter = (el) => {
    const target = parseInt(el.getAttribute('data-counter'))
    const duration = 2000
    const step = target / (duration / 16)
    let current = 0

    const update = () => {
      current += step
      if (current < target) {
        el.textContent = Math.floor(current).toLocaleString()
        requestAnimationFrame(update)
      } else {
        el.textContent = target.toLocaleString()
      }
    }

    update()
  }

  const observer = new IntersectionObserver((entries) => {
    entries.forEach(entry => {
      if (entry.isIntersecting) {
        animateCounter(entry.target)
        observer.unobserve(entry.target)
      }
    })
  }, { threshold: 0.5 })

  counters.forEach(counter => observer.observe(counter))
}

// Glitch effect on hover (for glitch-hover elements)
const initGlitchEffect = () => {
  const glitchElements = document.querySelectorAll('.glitch-hover')
  glitchElements.forEach(el => {
    el.addEventListener('mouseenter', () => {
      el.classList.add('glitching')
      setTimeout(() => el.classList.remove('glitching'), 300)
    })
  })
}

// Mobile menu: the links are plain anchors (`#mobile-menu` shows it through :target without
// JavaScript); with JavaScript the menu keeps aria-expanded in step, moves focus, and Escape closes it.
const initMobileMenu = () => {
  const menu = document.getElementById('mobile-menu')
  if (!menu) return
  const openers = document.querySelectorAll('[data-menu-open]')

  const setOpen = (open) => {
    menu.classList.toggle('open', open)
    openers.forEach(el => el.setAttribute('aria-expanded', String(open)))
    if (open) {
      const first = menu.querySelector('[data-menu-close]')
      if (first) first.focus()
    } else if (openers[0]) {
      openers[0].focus()
    }
  }

  openers.forEach(el => el.addEventListener('click', (e) => { e.preventDefault(); setOpen(true) }))
  menu.querySelectorAll('[data-menu-close]').forEach(el =>
    el.addEventListener('click', (e) => { e.preventDefault(); setOpen(false) }))
  menu.querySelectorAll('a[href]:not([data-menu-close])').forEach(el =>
    el.addEventListener('click', () => menu.classList.remove('open')))
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && menu.classList.contains('open')) setOpen(false)
  })
}

// Navigation menus (<details data-nav-dropdown>): they open without JavaScript; with it,
// opening one closes the others, and Escape or a click outside closes it (Escape returns focus).
const initNavDropdowns = () => {
  const menus = Array.from(document.querySelectorAll('details[data-nav-dropdown]'))
  if (menus.length === 0) return

  menus.forEach(menu => menu.addEventListener('toggle', () => {
    if (menu.open) menus.forEach(other => { if (other !== menu) other.open = false })
  }))

  document.addEventListener('click', (e) => {
    menus.forEach(menu => { if (menu.open && !menu.contains(e.target)) menu.open = false })
  })

  document.addEventListener('keydown', (e) => {
    if (e.key !== 'Escape') return
    menus.forEach(menu => {
      if (!menu.open) return
      const hadFocus = menu.contains(document.activeElement)
      menu.open = false
      if (hadFocus) menu.querySelector('summary').focus()
    })
  })
}

// Back to top button
const initBackToTop = () => {
  const btn = document.getElementById('back-to-top')
  if (!btn) return

  window.addEventListener('scroll', () => {
    if (window.scrollY > 500) {
      btn.classList.add('visible')
    } else {
      btn.classList.remove('visible')
    }
  }, { passive: true })

  btn.addEventListener('click', () => {
    // Only the public pages have this button, and nothing moves there: it jumps to the top.
    window.scrollTo({ top: 0, behavior: 'auto' })
  })
}

// Magnetic hover effect for buttons - DISABLED for flat design
const initMagneticButtons = () => {
  // Disabled - keeping buttons flat without movement
}

// Tilt effect for cards - DISABLED for flat design
const initCardTilt = () => {
  // Disabled - keeping cards flat without 3D tilt
}

// Download page: show the install guide for the visitor's system first. Without JavaScript every guide
// stays visible (the cards are plain links to them). A guide is hidden only when another one is chosen,
// and a #platform-... link in the address picks that guide.
const initPlatformPicker = () => {
  const picker = document.querySelector('[data-platform-picker]')
  if (!picker) return

  const cards = Array.from(picker.querySelectorAll('[data-platform]'))
  const guides = Array.from(document.querySelectorAll('[data-platform-guide]'))
  const names = guides.map((guide) => guide.dataset.platformGuide)

  const choose = (name) => {
    guides.forEach((guide) => {
      guide.hidden = guide.dataset.platformGuide !== name
    })
    cards.forEach((card) => {
      const selected = card.dataset.platform === name
      card.setAttribute('aria-current', selected ? 'true' : 'false')
    })
  }

  // The system the visitor's browser reports. Android is not one of our systems, so it gets no guide.
  const detect = () => {
    const ua = navigator.userAgent || ''
    if (/SteamDeck/i.test(ua)) return 'steam-deck'
    if (/Macintosh|Mac OS X/i.test(ua)) return 'mac'
    if (/Windows/i.test(ua)) return 'windows'
    if (/Linux/i.test(ua) && !/Android/i.test(ua)) return 'linux'
    return null
  }

  try {
    const fromHash = window.location.hash.replace(/^#platform-/, '')
    if (names.includes(fromHash)) {
      choose(fromHash)
    } else if (names.includes(detect())) {
      choose(detect())
    }
  } catch (_error) {
    // Keep every guide visible if the browser refuses to say what it is.
  }

  cards.forEach((card) => {
    card.addEventListener('click', (event) => {
      event.preventDefault()
      choose(card.dataset.platform)
      history.replaceState(null, '', `#platform-${card.dataset.platform}`)
      document.getElementById(`platform-${card.dataset.platform}`)?.scrollIntoView({ block: 'start' })
    })
  })
}

// <button data-copy-target="#id"> copies that element's text; <button data-copy-link="#id"> copies this
// page's full address with that anchor (the release notes' link beside each version).
const initCopyButtons = () => {
  document.querySelectorAll('[data-copy-target]').forEach((button) => {
    const source = document.querySelector(button.dataset.copyTarget)
    if (source) wireCopyButton(button, () => source.textContent.trim())
  })
  document.querySelectorAll('[data-copy-link]').forEach((button) => {
    wireCopyButton(button, () => new URL(button.dataset.copyLink, window.location.href).href)
  })
}

// A link to a release kept inside the closed "Earlier releases" block opens the block and goes there.
const openLinkedRelease = () => {
  if (!window.location.hash.startsWith('#release-')) return
  const target = document.getElementById(window.location.hash.slice(1))
  const closed = target && target.closest('details:not([open])')
  if (closed) {
    closed.open = true
    target.scrollIntoView({ block: 'start' })
  }
}
window.addEventListener('hashchange', openLinkedRelease)

// Test cases page (/qa, testing server only). Ticks, the result and the notes of each test case are
// kept in localStorage; "Copy my results" builds a plain-text report of every test case. The case
// index (id, title, what to attach on a failure) is in the data-cases attribute of #qa-root.
const initQa = () => {
  const root = document.getElementById('qa-root')
  if (!root) return
  const CASES = JSON.parse(root.dataset.cases)
  const PREFIX = 'bezgelor-qa-v1:'
  const memory = {}
  const load = (id) => {
    try {
      const stored = window.localStorage.getItem(PREFIX + id)
      if (stored) return JSON.parse(stored) || {}
    } catch (_error) {
      // storage blocked: fall back to memory
    }
    return memory[id] ? JSON.parse(memory[id]) : {}
  }
  const save = (id, state) => {
    memory[id] = JSON.stringify(state)
    try {
      window.localStorage.setItem(PREFIX + id, memory[id])
    } catch (_error) {
      // storage blocked: the state lasts until the page closes
    }
  }
  const clear = (id) => {
    delete memory[id]
    try {
      window.localStorage.removeItem(PREFIX + id)
    } catch (_error) {
      // nothing to remove
    }
  }
  const say = (text) => { document.getElementById('qa-msg').textContent = text }

  const refresh = (id) => {
    const result = load(id).result || ''
    const section = document.getElementById(`case-${id}`)
    const status = section && section.querySelector('[data-status]')
    if (status) {
      status.textContent = result
      status.className = `qa-status ${result}`
    }
    const link = document.querySelector(`[data-qa-toc="${id}"]`)
    if (link) link.className = result ? `qa-s-${result}` : ''
    const count = { PASS: 0, FAIL: 0, BLOCKED: 0 }
    CASES.forEach((c) => { const r = load(c.id).result; if (r in count) count[r] += 1 })
    const notRun = CASES.length - count.PASS - count.FAIL - count.BLOCKED
    document.getElementById('qa-summary').textContent =
      `${CASES.length} test cases: ${count.PASS} pass, ${count.FAIL} fail, ${count.BLOCKED} blocked, ${notRun} not run.`
  }

  const apply = (section) => {
    const id = section.dataset.case
    const state = load(id)
    const checks = state.checks || {}
    section.querySelectorAll('input[type=checkbox]').forEach((i) => { i.checked = !!checks[i.dataset.key] })
    section.querySelectorAll('input[type=radio]').forEach((i) => { i.checked = state.result === i.value })
    section.querySelector('[data-notes]').value = state.notes || ''
    refresh(id)
  }

  const mutate = (id, fn) => {
    const state = load(id)
    fn(state)
    save(id, state)
    refresh(id)
  }

  const report = () => {
    const lines = ['Test case results', `Date: ${new Date().toISOString().slice(0, 16).replace('T', ' ')} UTC`, '']
    CASES.forEach((c) => {
      const state = load(c.id)
      const done = Object.values(state.checks || {}).filter(Boolean).length
      lines.push(`${c.id}. ${c.title}: ${state.result || 'NOT RUN'}`)
      lines.push(`  Items ticked: ${done} of ${c.steps}`)
      if (state.notes && state.notes.trim()) lines.push(`  Notes: ${state.notes.trim().replace(/\n/g, '\n    ')}`)
      if (state.result === 'FAIL') lines.push(`  Attach:\n    ${c.failText.replace(/\n/g, '\n    ')}`)
      lines.push('')
    })
    return lines.join('\n')
  }

  document.querySelectorAll('.qa-case').forEach(apply)
  CASES.forEach((c) => refresh(c.id))

  document.addEventListener('change', (event) => {
    const input = event.target
    const section = input.closest && input.closest('.qa-case')
    if (!section) return
    const id = section.dataset.case
    if (input.type === 'checkbox') mutate(id, (s) => { s.checks = s.checks || {}; s.checks[input.dataset.key] = input.checked })
    else if (input.type === 'radio') mutate(id, (s) => { s.result = input.value })
  })
  document.addEventListener('input', (event) => {
    const area = event.target
    if (!area.hasAttribute || !area.hasAttribute('data-notes')) return
    mutate(area.closest('.qa-case').dataset.case, (s) => { s.notes = area.value })
  })
  document.addEventListener('click', async (event) => {
    const button = event.target.closest('button')
    if (!button) return
    if (button.hasAttribute('data-reset')) {
      const section = button.closest('.qa-case')
      if (window.confirm(`Reset test case ${section.dataset.case}? Ticks, result and notes are cleared.`)) {
        clear(section.dataset.case)
        apply(section)
      }
    } else if (button.id === 'qa-copyall') {
      const text = report()
      const box = document.getElementById('qa-report')
      const ok = await copyText(text)
      box.value = text
      if (ok) {
        say('Results copied. Paste them to the developer.')
        box.hidden = true
      } else {
        say('Copying is blocked in this browser: select all of the text below and copy it.')
        box.hidden = false
        box.focus()
        box.select()
      }
    }
  })
}

// Initialize all gaming animations on DOM ready
document.addEventListener('DOMContentLoaded', () => {
  initPlatformPicker()
  initCopyButtons()
  openLinkedRelease()
  initQa()
  initSmoothScroll()
  initCounterAnimation()
  initGlitchEffect()
  initBackToTop()
  initMobileMenu()
  initNavDropdowns()
  initMagneticButtons()
  initCardTilt()
})

// Re-initialize after LiveView navigation
window.addEventListener('phx:page-loading-stop', () => {
  // Small delay to ensure DOM is updated
  setTimeout(() => {
    initSmoothScroll()
    initCounterAnimation()
    initGlitchEffect()
    initBackToTop()
    initMagneticButtons()
    initCardTilt()
  }, 100)
})

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", _e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}

