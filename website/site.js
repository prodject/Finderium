(() => {
  'use strict';
  const repository = 'https://github.com/prodject/Finderium';
  const words = {
    en: {
      skip: 'Skip to content', features: 'Features', themes: 'Themes', eyebrow: 'A small upgrade. A whole new feeling.',
      heroFirst: 'Your Finder.', heroSecond: 'A little more you.', heroCopy: 'Beautiful tabs. Two folders side by side. Colors that feel like you. All inside the Finder you already know.',
      download: 'Download Finderium', releases: 'View releases', explore: 'Take a look around', opensource: 'Open source', caption: 'Same Finder. More personality.',
      introKicker: 'FAMILIAR, WITH A FEW NEW FAVORITES', introTitle: 'Make room for your workflow.', introCopy: 'Finderium adds a little possibility to your everyday folders. Your files, your shortcuts, and your familiar Finder stay right where they belong.',
      tabsTitle: 'A home for every tab.', tabsCopy: 'Drag to reorder. Switch with your keyboard. Bring back a closed folder with ⌘⇧T. A tidy workspace, at your pace.', newTab: 'NEW TAB',
      dualTitle: 'Two places. One window.', dualCopy: 'Bring neighboring tabs together in Dual Mode. Each side keeps its own navigation, search, and view controls.', dualLabel: 'DUAL MODE',
      moveTitle: 'Less juggling. More doing.', moveCopy: 'Cut with ⌘X, move with ⌘V. Finder still handles permissions, conflicts, and undo. Your habits come along.', moveLabel: 'MOVE FILES',
      dualKicker: 'SIDE BY SIDE FEELS RIGHT', dualHeading: 'A little less back and forth.', dualBody: 'Projects on the left. Everything you need on the right. Resize the divider, switch focus with ⌥Tab, and give both folders a place of their own.', dualHint: 'to pair or separate tabs',
      themeKicker: 'FIND YOUR COLOR', themeTitle: 'A Finder that feels like yours.', themeCopy: '18 palettes. Independent tab shapes and colors. A touch of glass, or something a little quieter.', mix: 'Mix & match', gallery: 'All the possibilities',
      detailShapes: '5 tab shapes', detailGlass: 'Optional glass & transparency', detailDensity: '3 interface densities',
      downloadKicker: 'A FRESH LOOK FOR FAMILIAR FOLDERS', downloadTitle: 'Your next favorite Finder.', downloadCopy: 'Made for Apple silicon. Built around your real Finder. Free to explore, open for everyone.',
      releaseNote: 'The latest build, straight from GitHub Releases.', noRelease: 'The first release is on its way. Follow the project on GitHub.', latest: 'Latest release',
      requirementsTitle: 'A quick note before you install.', requirementsCopy: 'Finderium is experimental. It requires macOS 27.2.1+, Apple silicon, disabled SIP and Library Validation, and the -arm64e_preview_abi boot argument. These changes reduce system protection.',
      setup: 'Read the setup guide before installing →', footerCopy: 'A little more possibility. Right inside Finder.',
      chromiumAlt: 'Dark Chromium theme with flowing sidebar corners', combineAlt: 'A dark Finder window with contrasting lavender tabs', galleryAlt: 'Finderium windows in blue, lavender and glass themes'
    },
    ru: {
      skip: 'Перейти к содержимому', features: 'Возможности', themes: 'Темы', eyebrow: 'Небольшое обновление. Совсем другое ощущение.',
      heroFirst: 'Ваш Finder.', heroSecond: 'С вашим характером.', heroCopy: 'Красивые вкладки. Две папки рядом. Цвета на ваш вкус. Всё это — внутри знакомого Finder.',
      download: 'Скачать Finderium', releases: 'Перейти к релизам', explore: 'Посмотреть поближе', opensource: 'Открытый код', caption: 'Тот же Finder. Больше индивидуальности.',
      introKicker: 'ПРИВЫЧНОЕ, С ПРИЯТНЫМИ ДОПОЛНЕНИЯМИ', introTitle: 'Больше места для ваших задач.', introCopy: 'Finderium добавляет новые возможности привычным папкам. Файлы, сочетания клавиш и знакомый Finder остаются на своих местах.',
      tabsTitle: 'Для каждой папки — вкладка.', tabsCopy: 'Меняйте порядок перетаскиванием. Переключайтесь с клавиатуры. Возвращайте закрытую папку по ⌘⇧T. Порядок в вашем ритме.', newTab: 'НОВАЯ ВКЛАДКА',
      dualTitle: 'Две папки. Одно окно.', dualCopy: 'Объедините соседние вкладки в Dual Mode. У каждой панели свои навигация, поиск и выбор вида.', dualLabel: 'ДВЕ ПАНЕЛИ',
      moveTitle: 'Меньше движений. Больше дела.', moveCopy: 'Вырезайте по ⌘X, перемещайте по ⌘V. Права доступа, конфликты и отмену обрабатывает Finder. Привычки менять не придётся.', moveLabel: 'ПЕРЕМЕЩЕНИЕ',
      dualKicker: 'РЯДОМ — УДОБНЕЕ', dualHeading: 'Поменьше туда-сюда.', dualBody: 'Проект слева. Всё нужное справа. Передвигайте разделитель, переключайте фокус по ⌥Tab — и у каждой папки будет своё место.', dualHint: 'объединить или разделить вкладки',
      themeKicker: 'НАЙДИТЕ СВОЙ ЦВЕТ', themeTitle: 'Finder, который похож на вас.', themeCopy: '18 палитр. Независимые форма и цвет вкладок. Немного стекла — или что-то более спокойное.', mix: 'Сочетание палитр', gallery: 'Все возможности',
      detailShapes: '5 форм вкладок', detailGlass: 'Стекло и прозрачность', detailDensity: '3 варианта плотности',
      downloadKicker: 'НОВЫЙ ОБЛИК ПРИВЫЧНЫХ ПАПОК', downloadTitle: 'Ваш новый любимый Finder.', downloadCopy: 'Для Apple silicon. Внутри настоящего Finder. Бесплатно и с открытым исходным кодом.',
      releaseNote: 'Последняя сборка прямо из GitHub Releases.', noRelease: 'Первый релиз готовится. Следите за проектом на GitHub.', latest: 'Последняя версия',
      requirementsTitle: 'Перед установкой — важная деталь.', requirementsCopy: 'Finderium — экспериментальное приложение. Требуются macOS 27.2.1+, Apple silicon, отключённые SIP и Library Validation, а также параметр загрузки -arm64e_preview_abi. Эти изменения снижают защиту системы.',
      setup: 'Прочитайте инструкцию перед установкой →', footerCopy: 'Чуть больше возможностей. Прямо в Finder.',
      chromiumAlt: 'Тёмная тема Chromium с плавным закруглением бокового меню', combineAlt: 'Тёмное окно Finder с лавандовой панелью вкладок', galleryAlt: 'Окна Finderium с синими, лавандовыми и стеклянными темами'
    }
  };
  const previews = {
    chromium: { file: 'Chromium.png', alt: 'chromiumAlt' },
    combine: { file: 'Combine-themes.png', alt: 'combineAlt' },
    gallery: { file: 'Themes.png', alt: 'galleryAlt' },
    glacier: { file: 'theme/Glacier.png', label: 'Glacier' },
    pearl: { file: 'theme/Pearl.png', label: 'Pearl' },
    floating: { file: 'theme/Floating Glass.png', label: 'Floating Glass' },
    twilight: { file: 'theme/Twitlight.png', label: 'Twilight' },
    candy: { file: 'theme/Candy.png', label: 'Candy' }
  };
  function previewAlt(name) {
    const preview = previews[name];
    return preview.alt ? words[language][preview.alt] : `${preview.label} — Finderium`;
  }
  let language = navigator.language.toLowerCase().startsWith('ru') ? 'ru' : 'en';
  try { const saved = localStorage.getItem('finderium-language'); if (Object.hasOwn(words, saved)) language = saved; } catch (_) { /* storage is optional */ }
  let selectedTheme = 'chromium';
  let release = null;
  let noRelease = false;
  const languageButton = document.getElementById('language');
  const image = document.getElementById('theme-image');
  const tabs = Array.from(document.querySelectorAll('[data-theme]'));
  const safeGitHubURL = value => {
    try { const url = new URL(value); return url.protocol === 'https:' && url.hostname === 'github.com' && url.pathname.startsWith('/prodject/Finderium/releases/') ? url.href : null; }
    catch (_) { return null; }
  };
  function updateDownload() {
    const copy = words[language];
    const link = release?.download || release?.url || (noRelease ? `${repository}/releases` : `${repository}/releases/latest`);
    document.querySelectorAll('[data-release-link]').forEach(node => { node.href = link; });
    document.querySelectorAll('[data-release-cta]').forEach(node => { node.textContent = noRelease ? copy.releases : copy.download; });
    document.getElementById('release-note').textContent = release ? `${copy.latest} · ${release.version} · macOS 27.2.1+` : noRelease ? copy.noRelease : copy.releaseNote;
  }
  function setLanguage(next) {
    language = next;
    document.documentElement.lang = language;
    document.querySelectorAll('[data-i18n]').forEach(node => { const text = words[language][node.dataset.i18n]; if (text) node.textContent = text; });
    languageButton.textContent = language === 'en' ? 'RU' : 'EN';
    languageButton.setAttribute('aria-label', language === 'en' ? 'Switch to Russian' : 'Switch to English');
    document.getElementById('setup-link').href = language === 'en' ? `${repository}#manual-installation` : `${repository}/blob/main/README-RU.MD#ручная-установка`;
    image.alt = previewAlt(selectedTheme);
    updateDownload();
  }
  function selectTheme(name) {
    if (!(name in previews)) return;
    selectedTheme = name;
    tabs.forEach(tab => { const selected = tab.dataset.theme === name; tab.setAttribute('aria-selected', String(selected)); tab.tabIndex = selected ? 0 : -1; });
    document.getElementById('theme-panel').setAttribute('aria-labelledby', `tab-${name}`);
    image.src = `assets/${previews[name].file}`;
    image.alt = previewAlt(name);
  }
  tabs.forEach((tab, index) => {
    tab.addEventListener('click', () => selectTheme(tab.dataset.theme));
    tab.addEventListener('keydown', event => {
      let next;
      if (event.key === 'ArrowRight') next = (index + 1) % tabs.length;
      else if (event.key === 'ArrowLeft') next = (index + tabs.length - 1) % tabs.length;
      else if (event.key === 'Home') next = 0;
      else if (event.key === 'End') next = tabs.length - 1;
      else return;
      event.preventDefault(); selectTheme(tabs[next].dataset.theme); tabs[next].focus();
    });
  });
  languageButton.addEventListener('click', () => {
    setLanguage(language === 'en' ? 'ru' : 'en');
    try { localStorage.setItem('finderium-language', language); } catch (_) { /* storage is optional */ }
  });
  setLanguage(language);
  fetch('https://api.github.com/repos/prodject/Finderium/releases/latest', { headers: { Accept: 'application/vnd.github+json' }, signal: AbortSignal.timeout(6000) })
    .then(async response => {
      if (response.status === 404) { noRelease = true; return; }
      if (!response.ok) return;
      const data = await response.json();
      if (data.draft || data.prerelease || !/^v?\d+(?:\.\d+){0,3}$/.test(data.tag_name)) return;
      const url = safeGitHubURL(data.html_url);
      if (!url) return;
      const version = data.tag_name.replace(/^v/, '');
      const names = [`Finderium-${version}.dmg`, `Finderium-v${version}.dmg`, `Finderium-v.${version}.dmg`];
      const asset = (Array.isArray(data.assets) ? data.assets : []).find(item => names.includes(item.name) && safeGitHubURL(item.browser_download_url));
      release = { version, url, download: asset ? safeGitHubURL(asset.browser_download_url) : null };
    })
    .catch(() => { /* Keep the stable GitHub latest-release link on timeout/rate limit. */ })
    .finally(updateDownload);
})();
