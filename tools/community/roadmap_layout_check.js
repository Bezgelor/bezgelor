// Layout check of the roadmap chips, run in a headless browser by the roadmap tests (the poster's test in
// tools/community/test_roadmap.py and the page's test in apps/bezgelor_portal/test). It measures every chip on the
// rendered page or poster and writes the result as JSON into a pre element whose id is rm-layout-report.
//
// A row is a run of chips that sit on one line of a list: a chip starts a new row when its top is below the bottom of
// the chips already in the row. For every row the chips must share one top, one height and one vertical centre
// (tolerance 0.5 px); every icon box must have the same size, and its centre must sit at the same offset from its
// chip's centre in every chip, whatever the state.
(function () {
  var TOL = 0.5;
  var STATE_BY_CLASS = { v: 'validated', t: 'played-through', s: 'simulated', p: 'in-progress', u: 'untested' };
  var chips = Array.prototype.slice.call(document.querySelectorAll('.rm-chip, .chip'));
  var problems = [];
  var states = {};
  var heights = [];
  var iconW = [];
  var iconH = [];
  var offsets = [];
  var rows = 0;

  function spread(values) {
    return values.length ? [Math.min.apply(null, values), Math.max.apply(null, values)] : [0, 0];
  }
  function stateOf(icon) {
    if (icon.getAttribute('data-state')) return icon.getAttribute('data-state');
    var letters = icon.className.split(/\s+/).filter(function (k) { return STATE_BY_CLASS[k]; });
    return letters.length ? STATE_BY_CLASS[letters[0]] : '';
  }

  // Group chips by list, then by row within the list (rows in document order).
  var lists = [];
  chips.forEach(function (chip) {
    var list = chip.closest('ul') || chip.parentElement;
    if (lists.indexOf(list) < 0) lists.push(list);
  });
  lists.forEach(function (list) {
    var items = chips.filter(function (c) { return (c.closest('ul') || c.parentElement) === list; }).map(function (c) {
      var r = c.getBoundingClientRect();
      var icon = c.querySelector('.rm-ring, .ring');
      var ir = icon.getBoundingClientRect();
      var state = stateOf(icon);
      states[state] = true;
      heights.push(r.height);
      iconW.push(ir.width);
      iconH.push(ir.height);
      offsets.push((ir.top + ir.height / 2) - (r.top + r.height / 2));
      return { top: r.top, bottom: r.bottom, height: r.height, centre: r.top + r.height / 2,
               iconTop: ir.top, iconH: ir.height, state: state, label: c.textContent.trim() };
    });
    items.sort(function (a, b) { return a.top - b.top || 0; });
    var row = null;
    items.forEach(function (it) {
      if (!row || it.top > row.bottom - TOL) {
        row = { items: [], bottom: it.bottom };
        rows += 1;
      }
      row.items.push(it);
      row.bottom = Math.max(row.bottom, it.bottom);
      if (row.items.length > 1) {
        var first = row.items[0];
        if (Math.abs(it.top - first.top) > TOL) problems.push('row: chips differ in top: ' + first.label + ' / ' + it.label);
        if (Math.abs(it.height - first.height) > TOL) problems.push('row: chips differ in height: ' + first.label + ' / ' + it.label);
        if (Math.abs(it.centre - first.centre) > TOL) problems.push('row: chips differ in centre: ' + first.label + ' / ' + it.label);
      }
    });
  });

  var hs = spread(heights), iw = spread(iconW), ih = spread(iconH), off = spread(offsets);
  if (hs[1] - hs[0] > TOL) problems.push('chip heights differ: ' + hs.join(' to '));
  if (iw[1] - iw[0] > TOL || ih[1] - ih[0] > TOL) problems.push('icon boxes differ in size: ' + iw.concat(ih).join(' '));
  if (off[1] - off[0] > TOL) problems.push('icon centre differs from chip centre by ' + off.join(' to '));

  var report = {
    chips: chips.length, rows: rows, states: Object.keys(states).sort(),
    heights: hs, iconWidths: iw, iconHeights: ih, centreOffsets: off, problems: problems
  };
  var pre = document.createElement('pre');
  pre.id = 'rm-layout-report';
  pre.textContent = JSON.stringify(report);
  document.body.appendChild(pre);
})();
