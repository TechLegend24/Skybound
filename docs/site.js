const tape = document.getElementById('tape');
if (tape) {
  const names = {0:'N',90:'E',180:'S',270:'W'}, one = Array.from({length:24}, (_, i) => `<span>${names[i*15] ?? String(i*15).padStart(3,'0')}</span>`).join('');
  tape.innerHTML = one + one;
}
const copy = document.getElementById('copy');
if (copy) copy.onclick = async () => {
  const code = document.getElementById('cmd');
  try { await navigator.clipboard.writeText(code.textContent); copy.textContent = 'Copied'; }
  catch { getSelection().selectAllChildren(code); copy.textContent = 'Press ⌘C'; }
  setTimeout(() => copy.textContent = 'Copy', 2000);
};
// On the gallery, a click shows the picture large.
if (document.title.startsWith('Gallery')) {
  const box = document.body.appendChild(document.createElement('dialog')), big = box.appendChild(new Image());
  box.onclick = () => box.close();
  for (const f of document.querySelectorAll('figure')) {
    const img = f.querySelector('img');
    f.dataset.big = ''; f.tabIndex = 0;
    f.onclick = () => { big.src = img.src; big.alt = img.alt; box.showModal(); };
    f.onkeydown = e => { if (e.key === 'Enter') f.onclick(); };
  }
}

// The front page moves as you scroll.
const hero = document.querySelector('.hero');
if (hero) {
  document.documentElement.classList.add('js');
  document.body.classList.add('home-page');
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const line = document.querySelector('[data-words]');
  line.innerHTML = line.textContent.split(' ').map(w => `<span>${w}</span>`).join(' ');
  const words = line.querySelectorAll('span'), show = document.querySelector('.showcase');
  const frames = show.querySelectorAll('.frames img'), captions = show.querySelectorAll('.captions>div');
  // How far through a tall section the window has come, 0 to 1.
  const through = e => Math.min(1, Math.max(0, -e.getBoundingClientRect().top / (e.offsetHeight - innerHeight)));
  const move = () => {
    hero.style.setProperty('--p', still ? 0 : through(hero));
    const r = line.getBoundingClientRect(), read = (innerHeight * .85 - r.top) / (r.height + innerHeight * .3);
    words.forEach((w, i) => w.classList.toggle('on', i / words.length < read));
    const at = Math.min(frames.length - 1, Math.floor(through(show) * frames.length));
    frames.forEach((f, i) => f.classList.toggle('on', i === at));
    captions.forEach((c, i) => c.classList.toggle('on', i === at));
  };
  addEventListener('scroll', move, { passive: true });
  addEventListener('resize', move);
  move();
  // Sections rise into place, and their numbers count up.
  const seen = new IntersectionObserver(list => list.forEach(x => {
    if (!x.isIntersecting) return;
    x.target.classList.add('seen'); seen.unobserve(x.target);
    for (const b of x.target.querySelectorAll('[data-count]')) {
      const end = +b.dataset.count, began = performance.now();
      const step = now => { const k = Math.min(1, (now - began) / 1100); b.textContent = Math.round(end * (1 - (1 - k) ** 3)); if (k < 1) requestAnimationFrame(step); };
      if (!still) requestAnimationFrame(step);
    }
  }), { threshold: .15 });
  document.querySelectorAll('.reveal').forEach(e => seen.observe(e));
  const compare = document.querySelector('.compare');
  compare.querySelector('input').oninput = e => compare.style.setProperty('--x', e.target.value + '%');
}

// A short note on the first visit only, about how this was made.
(() => {
  let seen = false;
  try { seen = localStorage.getItem('ai-note') === '1'; } catch { }
  if (seen) return;
  const note = document.body.appendChild(document.createElement('dialog'));
  note.className = 'notice';
  note.setAttribute('aria-labelledby', 'notice-title');
  note.innerHTML = '<h3 id="notice-title">Made with AI</h3><p>Skybound and this site were largely produced by Claude, an AI model, under a person’s direction. Expect the odd mistake. It is a game, not a flight trainer.</p><form method="dialog"><button>Got it</button> <a href="about.html">How it was made</a></form>';
  note.addEventListener('close', () => { try { localStorage.setItem('ai-note', '1'); } catch { } });
  note.showModal();
})();
