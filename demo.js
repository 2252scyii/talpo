(() => {
  // Keep the headline on one line when a wider system font is used.
  const heading = document.querySelector('#headline')
  function fitHeading() {
    heading.style.fontSize = ''
    heading.style.whiteSpace = 'nowrap'
    if (window.innerWidth < 761) { heading.style.whiteSpace = ''; return }
    const size = parseFloat(getComputedStyle(heading).fontSize)
    const available = heading.clientWidth - 5
    if (heading.scrollWidth > heading.clientWidth) {
      const ratio = Math.max(.73, available / heading.scrollWidth)
      heading.style.fontSize = size * ratio + 'px'
    }
    heading.style.whiteSpace = ''
  }
  fitHeading()
  window.addEventListener('resize', fitHeading)
  document.fonts.ready.then(fitHeading)

  const demo = document.querySelector('.demo')
  const playback = demo.querySelector('.playback')
  const steps = [...demo.querySelectorAll('.steps button')]
  const bars = [...demo.querySelectorAll('.wave i')]
  const pointer = demo.querySelector('.pointer')
  const bubble = demo.querySelector('.bubble')
  const text = bubble.querySelector('.utterance')
  const phrase = text.textContent
  const ring = demo.querySelector('.click-ring')
  const field = demo.querySelector('.field')
  const reduced = matchMedia('(prefers-reduced-motion: reduce)')
  let playing = !reduced.matches
  let elapsed = playing ? 900 : 1450
  let frame, previous, active
  const progress = (ms, duration) => Math.min(1, Math.max(0, (elapsed - ms) / duration))
  const smooth = x => x * x * (3 - 2 * x)

  function draw() {
    const step = elapsed < 2000 ? 0 : elapsed < 3680 ? 1 : 2
    if (active !== step) {
      active = step
      steps.forEach((button, i) => button.setAttribute('aria-pressed', String(step === i)))
      demo.classList.toggle('moving', step !== 0)
    }
    if (!step) {
      const words = elapsed < 390 ? 'Listening…' : elapsed < 810 ? 'Coffee' : phrase
      if (text.textContent !== words) text.textContent = words
      bars.forEach((bar, i) => {
        const wave = Math.sin(elapsed / 92 + i * 1.87) * Math.sin(elapsed / 172 + i)
        bar.style.transform = 'scaleY(' + (playing ? 0.82 + 0.3 * wave : 1) + ')'
      })
    } else if (text.textContent !== phrase) text.textContent = phrase

    // The pointer arcs into the field. The label follows just above it.
    const travel = smooth(progress(2220, 1280))
    demo.style.setProperty('--travel', travel)
    demo.style.setProperty('--arc', Math.sin(travel * Math.PI))
    const tap = progress(3800, 420)
    const paste = smooth(progress(3820, 175))
    const fade = 1 - smooth(progress(5390, 290))
    const enter = smooth(progress(0, 190))
    bubble.style.opacity = (1 - paste) * enter
    bubble.style.transform = 'translateY(' + (paste * 68) + '%) scale(' + (0.94 + enter * 0.06 - paste * 0.36) + ')'
    pointer.style.opacity = fade * enter
    pointer.style.transform = 'scale(' + (1 - Math.sin(tap * Math.PI) * 0.13) + ')'
    ring.style.opacity = Math.sin(tap * Math.PI)
    ring.style.transform = 'translate(-50%, -50%) scale(' + (0.18 + tap * 1.4) + ')'
    demo.classList.toggle('pasted', elapsed >= 3930)
    field.style.setProperty('--text-opacity', step === 2 ? fade : enter)
  }

  function tick(now) {
    if (previous != null) elapsed = (elapsed + now - previous) % 5680
    previous = now
    draw()
    frame = requestAnimationFrame(tick)
  }

  function syncPlayback() {
    cancelAnimationFrame(frame)
    previous = null
    demo.classList.toggle('stopped', !playing)
    playback.setAttribute('aria-label', playing ? 'Pause demo' : 'Play demo')
    draw()
    if (playing && !document.hidden) frame = requestAnimationFrame(tick)
  }

  document.addEventListener('visibilitychange', syncPlayback)
  playback.addEventListener('click', () => {
    playing = !playing
    syncPlayback()
  })
  steps.forEach((button, i) => button.addEventListener('click', () => {
    elapsed = [1250, playing ? 2200 : 2970, playing ? 3680 : 4250][i]
    previous = null
    draw()
  }))
  reduced.addEventListener('change', () => {
    playing = !reduced.matches
    elapsed = 1450
    syncPlayback()
  })
  playback.hidden = false
  syncPlayback()
})()
