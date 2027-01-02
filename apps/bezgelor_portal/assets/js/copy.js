// Copy buttons. A click copies the text, and the button's [data-copy-feedback] element says "Copied", or
// "Copy failed", for two seconds. On an ordinary page app.js wires them (`initCopyButtons`): without
// JavaScript the button stays hidden (it carries the `hidden` attribute) and the text stays selectable.
const copyText = async (text) => {
  if (navigator.clipboard && window.isSecureContext) {
    try {
      await navigator.clipboard.writeText(text)
      return true
    } catch (_error) {
      // fall through to the textarea method
    }
  }
  const area = document.createElement('textarea')
  area.value = text
  area.setAttribute('readonly', '')
  area.style.position = 'fixed'
  area.style.opacity = '0'
  document.body.appendChild(area)
  area.select()
  let copied = false
  try {
    copied = document.execCommand('copy')
  } catch (_error) {
    copied = false
  }
  document.body.removeChild(area)
  return copied
}

export const wireCopyButton = (button, text) => {
  button.hidden = false
  const feedback = button.querySelector('[data-copy-feedback]')
  let timer = null
  button.addEventListener('click', async () => {
    const ok = await copyText(text())
    if (feedback) feedback.textContent = ok ? 'Copied' : 'Copy failed'
    button.dataset.copied = ok ? 'true' : 'false'
    clearTimeout(timer)
    timer = setTimeout(() => {
      if (feedback) feedback.textContent = ''
      delete button.dataset.copied
    }, 2000)
  })
}

// In a LiveView: <button id="..." phx-hook="CopyButton" data-copy-lines="#list code"> copies the text of
// every element that selector finds, one on a line. The copy runs in the click itself, because a browser
// may refuse one that waits for the server's answer.
export const CopyButton = {
  mounted() {
    wireCopyButton(this.el, () =>
      Array.from(document.querySelectorAll(this.el.dataset.copyLines), (el) => el.textContent.trim()).join('\n')
    )
  },
}
