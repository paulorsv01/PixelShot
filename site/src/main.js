import './style.css'
import { measureStage } from './measure.js'

measureStage(document.querySelector('.stage'))

for (const button of document.querySelectorAll('[data-copy]')) {
  const label = button.querySelector('[data-label]') ?? button
  const text = label.textContent
  let timer
  button.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(document.querySelector(button.dataset.copy).textContent.trim())
      label.textContent = button.dataset.done ?? 'Copied'
    } catch {
      location.hash = 'install'
      label.textContent = 'Copy it from below'
    }
    clearTimeout(timer)
    timer = setTimeout(() => { label.textContent = text }, 2500)
  })
}

for (const compare of document.querySelectorAll('.compare')) {
  const input = compare.querySelector('input')
  const update = () => compare.style.setProperty('--at', `${input.value}%`)
  input.addEventListener('input', update)
  update()
}
