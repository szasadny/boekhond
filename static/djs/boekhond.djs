shh Baseline werkt zonder JS; alles hieronder is feature-detected en additief.
shh Plain JS: Dogescript's keyword-syntax mis-compileert echte DOM-code.
(function () {
  'use strict';

  function verrijkMemoriaal() {
    var tbody = document.querySelector('tbody[data-regels]');
    if (!tbody) { return; }

    var knop = document.createElement('button');
    knop.type = 'button';
    knop.textContent = '+ regel';
    knop.className = 'regel-toevoegen';
    knop.addEventListener('click', function () {
      var laatste = tbody.lastElementChild;
      if (!laatste) { return; }
      var kopie = laatste.cloneNode(true);
      kopie.querySelectorAll('[name^="regel_"]').forEach(function (el) {
        if (el.tagName === 'SELECT') { el.selectedIndex = 0; } else { el.value = ''; }
      });
      tbody.appendChild(kopie);
    });
    tbody.closest('table').after(knop);
  }

  function extVan(naam) {
    var punt = naam.lastIndexOf('.');
    if (punt < 0) { return ''; }
    return naam.slice(punt + 1).toLowerCase();
  }

  shh De limieten komen van de server (accept, data-max-bytes); alleen UX, de server hervalideert.
  function limietenVan(input) {
    var exts = input.accept.split(',').map(function (a) { return a.trim().toLowerCase(); })
      .filter(function (a) { return a.charAt(0) === '.'; })
      .map(function (a) { return a.slice(1); });
    return { exts: exts, maxBytes: Number(input.dataset.maxBytes) };
  }

  function bestandFout(bestand, limieten) {
    if (limieten.exts.indexOf(extVan(bestand.name)) < 0) {
      return 'Alleen ' + limieten.exts.join(', ') + ' toegestaan.';
    }
    if (bestand.size > limieten.maxBytes) {
      return 'Bestand is te groot (max ' + Math.floor(limieten.maxBytes / 1048576) + ' MB).';
    }
    return '';
  }

  function verrijkUpload(input) {
    var limieten = limietenVan(input);
    var form = input.form;

    var status = document.createElement('p');
    status.className = 'upload-status';
    status.setAttribute('aria-live', 'polite');
    input.parentNode.insertAdjacentElement('afterend', status);

    function toon() {
      if (input.files.length === 0) { status.textContent = ''; status.classList.remove('fout'); return; }
      var fout = bestandFout(input.files[0], limieten);
      status.textContent = fout ? fout : ('Gekozen: ' + input.files[0].name);
      status.classList.toggle('fout', !!fout);
    }

    input.addEventListener('change', toon);

    if (form) {
      form.addEventListener('submit', function (e) {
        if (input.files.length === 0) { return; }
        if (bestandFout(input.files[0], limieten)) {
          e.preventDefault();
          toon();
        }
      });
    }

    var zone = input.closest('label') || input.parentNode;
    zone.classList.add('dropzone');
    ['dragenter', 'dragover'].forEach(function (naam) {
      zone.addEventListener(naam, function (e) { e.preventDefault(); zone.classList.add('sleep'); });
    });
    ['dragleave', 'drop'].forEach(function (naam) {
      zone.addEventListener(naam, function (e) { e.preventDefault(); zone.classList.remove('sleep'); });
    });
    zone.addEventListener('drop', function (e) {
      if (!e.dataTransfer || e.dataTransfer.files.length === 0) { return; }
      input.files = e.dataTransfer.files;
      toon();
    });
  }

  document.addEventListener('DOMContentLoaded', function () {
    verrijkMemoriaal();
    document.querySelectorAll('input[type="file"][data-upload]').forEach(verrijkUpload);
  });
})();
