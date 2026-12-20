'use strict'
const words = {
  library: ['Asset library','素材库','Библиотека'],
  title: ['Avatar integrations','虚拟形象集成','Интеграции аватара'],
  tested: ['91 joints tested on iOS','iOS 已验证 91 个关节','Проверено на iOS · 91 сустав'],
  bundled: ['Included in the game client','游戏客户端内置','В составе клиента игры'],
  approved: ['Approved in Studio ↗','Studio 审核通过 ↗','Одобрено в Studio ↗'],
  preview: ['View in 3D ↗','查看 3D 模型 ↗','Открыть в 3D ↗'],
  code: ['Swift example','Swift 示例','Пример Swift'],
  copy: ['Copy','复制','Копировать'],
  copied: ['Copied','已复制','Скопировано'],
  browse: ['Avatar catalog','虚拟形象目录','Каталог аватаров'],
  find: ['Search names or creators','搜索名称或创作者','Имя аватара или автора'],
  all: ['All','全部','Все'],
  empty: ['No matches. Try another name or project.','未找到结果，请尝试其他名称或项目。','Ничего не найдено. Измените имя или проект.'],
  more: ['Show more','加载更多','Показать ещё'],
  pack: ['SDK release ↗','SDK 版本 ↗','Релиз SDK ↗'],
  prev: ['Previous avatar','上一个虚拟形象','Предыдущий аватар'],
  next: ['Next avatar','下一个虚拟形象','Следующий аватар'],
  allLegend: ['Select an avatar to see its creator, projects and Swift code.','选择形象即可查看创作者、项目和 Swift 代码。','Выберите аватара, чтобы увидеть автора, проекты и пример кода.'],
  mirrorLegend: ['Tested with the Mirror loader on iOS. Availability depends on the app version.','已在 iOS 上通过 Mirror 加载测试。实际可用性取决于应用版本。','Модели прошли проверку загрузки в Mirror на iOS. Состав каталога зависит от версии приложения.'],
  omobaLegend: ['15 in the game client · 1 approved in Studio. OMOBA uses a separate game model.','客户端内置 15 个，Studio 已批准 1 个。OMOBA 使用独立的游戏模型。','15 в клиенте игры и 1 одобрен в Studio. OMOBA использует отдельные игровые модели.']
}
const $ = id => document.getElementById(id)
const langs = ['en','zh','ru']
let lang = 'en'
try { lang = localStorage.getItem('ekza-assets-language') || lang } catch {}
if (!langs.includes(lang)) lang = 'en'
const tr = key => words[key][langs.indexOf(lang)]
const rows = window.ekzaGallery
const thumb = row => 'https://ekza.mypinata.cloud/ipfs/' + row.thumb
const create = (tag, text) => {
  const node = document.createElement(tag)
  if (text) node.textContent = text
  return node
}
let selected = rows.find(row => encodeURIComponent(row.id) === location.hash.slice(1)) || rows[0]
let filter = 'all', limit = 36, matches = rows
function show(row) {
  selected = row
  $('name').textContent = row.name
  $('author').textContent = row.author
  $('collection').textContent = row.collection
  $('portrait').src = thumb(row)
  $('portrait').alt = row.name
  $('figure').href = $('preview').href = 'https://hub.ekza.io/library/#' + encodeURIComponent(row.key)
  $('size').href = row.model
  $('size').textContent = 'USDZ · ' + (row.bytes / 1000000).toLocaleString(lang,{maximumFractionDigits:2}) + ' MB ↗'
  $('game').hidden = !row.omoba
  $('status').replaceChildren()
  if (row.omoba === 'approved') {
    const link = create('a', tr('approved'))
    link.href = 'https://registry.ekza.io/v2/avatars?project=omoba'
    $('status').append(link)
  } else if (row.omoba) $('status').textContent = tr(row.omoba)
  const pos = matches.indexOf(row)
  $('index').textContent = (pos < 0 ? '–' : pos + 1) + ' / ' + matches.length
  $('next').disabled = $('prev').disabled = matches.length < 2
  $('copy').textContent = tr('copy')
  document.querySelector('code').textContent = [
    'import Foundation', 'import EkzaAvatars', '',
    'func loadAvatar() async throws -> Data? {',
    '    let catalog = try CommunityCatalog()',
    '    let id = "' + row.id + '"',
    '    guard let avatar = catalog.avatars.first(where: { $0.id == id }) else { return nil }',
    '    return try await catalog.withModelFile(for: avatar) { url in',
    '        try Data(contentsOf: url)', '    }','}'
  ].join('\n')
  for (const card of $('cards').children) card.setAttribute('aria-pressed',String(card.dataset.id === row.id))
}
function select(row) {
  history.replaceState(null, '', '#' + encodeURIComponent(row.id))
  show(row)
}
function render() {
  const term = $('find').value.trim().toLowerCase()
  const results = rows.filter(r => [r.name,r.author,r.collection].join(' ').toLowerCase().includes(term))
  const groups = {all:results, mirror:results, omoba:results.filter(r => r.omoba)}
  matches = groups[filter]
  for (const button of document.querySelectorAll('[data-filter]')) {
    button.setAttribute('aria-pressed', String(button.dataset.filter === filter))
    button.querySelector('b').textContent = groups[button.dataset.filter].length
  }
  $('legend').textContent = tr(filter + 'Legend')
  $('cards').replaceChildren()
  for (const row of matches.slice(0,limit)) {
    const card = create('button')
    card.dataset.id = row.id
    const img = create('img')
    img.loading = 'lazy'
    img.alt = ''
    img.src = thumb(row)
    card.append(img,create('strong',row.name),create('span',row.author),create('small',row.omoba ? 'Mirror  +  OMOBA' : 'Mirror'))
    card.onclick = () => {
      select(row)
      $('hero').scrollIntoView({block:'start',behavior:matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth'})
      $('preview').focus({preventScroll:true})
    }
    $('cards').append(card)
  }
  $('empty').hidden = !!matches.length
  $('more').hidden = limit >= matches.length
  if (matches.length && !matches.includes(selected)) select(matches[0])
  else show(selected)
}
function localize() {
  document.documentElement.lang = lang === 'zh' ? 'zh-CN' : lang
  document.title = 'Ekza · ' + tr('browse')
  $('lang').value = lang
  for (const node of document.querySelectorAll('[data-ui]')) node.textContent = tr(node.dataset.ui)
  for (const id of ['prev','next','find']) $(id).setAttribute('aria-label',tr(id))
  $('find').placeholder = tr('find')
  render()
}
$('lang').onchange = event => {
  lang = event.target.value
  try { localStorage.setItem('ekza-assets-language',lang) } catch {}
  localize()
}
$('sample').onclick = () => {
  $('snippet').hidden = !$('snippet').hidden
  $('sample').setAttribute('aria-expanded',String(!$('snippet').hidden))
}
$('copy').onclick = async () => {
  const code = document.querySelector('code')
  try {
    await navigator.clipboard.writeText(code.textContent)
    $('copy').textContent = tr('copied')
  } catch {
    const range = document.createRange()
    range.selectNodeContents(code)
    getSelection().removeAllRanges()
    getSelection().addRange(range)
  }
}
for (const button of document.querySelectorAll('[data-filter]')) button.onclick = () => {
  filter = button.dataset.filter
  limit = 36
  render()
}
$('more').onclick = () => { limit += 36; render() }
$('find').oninput = () => { limit = 36; render() }
for (const [key,step] of [['prev',-1],['next',1]]) $(key).onclick = () => {
  if (matches.length) select(matches[(matches.indexOf(selected) + step + matches.length) % matches.length])
}
localize()
