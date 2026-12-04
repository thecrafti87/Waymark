// Nur Vorschau-Verhalten: Tooltips, Umschalter, Hilfezeile, Seiten in den Einstellungen.
(function () {
  var box = document.createElement('div');
  box.className = 'tip';
  document.body.appendChild(box);
  document.addEventListener('mousemove', function (e) {
    var el = e.target.closest('[data-tip]');
    if (!el) { box.style.display = 'none'; return; }
    box.textContent = el.getAttribute('data-tip');
    box.style.display = 'block';
    var x = Math.min(e.clientX + 14, window.innerWidth - box.offsetWidth - 8);
    var y = e.clientY + 18;
    if (y + box.offsetHeight > window.innerHeight - 8) { y = e.clientY - box.offsetHeight - 10; }
    box.style.left = x + 'px';
    box.style.top = y + 'px';
  });
  var line = document.querySelector('.helpline p');
  if (line) {
    document.querySelectorAll('[data-help]').forEach(function (el) {
      el.addEventListener('mouseenter', function () { line.textContent = el.getAttribute('data-help'); });
    });
  }
  document.addEventListener('click', function (e) {
    var seg = e.target.closest('.seg .btn, .tabs .tab');
    if (seg && !seg.classList.contains('wide') && seg.parentNode.children.length > 1) {
      Array.prototype.forEach.call(seg.parentNode.children, function (c) { c.classList.remove('on'); });
      seg.classList.add('on');
    }
    var go = e.target.closest('[data-go]');
    if (go) {
      var id = go.getAttribute('data-go');
      document.querySelectorAll('[data-go]').forEach(function (b) { b.classList.toggle('on', b === go); });
      document.querySelectorAll('[data-page]').forEach(function (p) { p.classList.toggle('on', id === 'all' || p.getAttribute('data-page') === id); });
      go.closest('.set').classList.toggle('showall', id === 'all');
    }
  });
  var a = location.hash && document.querySelector('[data-go="' + location.hash.slice(1) + '"]'); if (a) { a.click(); }
})();
