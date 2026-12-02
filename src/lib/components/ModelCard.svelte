<!--
  The BirdNET model of the project: BirdNET's own global model (downloaded
  once, shared by all projects) or the user's own classifier. Changes go
  into the settings draft; the save bar writes them to the settings file.
-->
<script lang="ts">
  import { onMount } from 'svelte';
  import Card from './Card.svelte';
  import Button from './Button.svelte';
  import Badge from './Badge.svelte';
  import Pills from './Pills.svelte';
  import ProgressBar from './ProgressBar.svelte';
  import { pickFile, showFolder } from '$lib/backend/tauri';
  import { project } from '$lib/backend/project.svelte';
  import { settings, id } from '$lib/backend/settings.svelte';
  import { model, loadModelInfo, downloadModel, stopModelDownload } from '$lib/backend/model.svelte';
  import { t } from '$lib/i18n';

  const f = $derived(project.facts);
  const info = $derived(model.info);

  onMount(() => {
    if (!model.info && project.folder) loadModelInfo(project.folder);
  });

  // ---- the settings draft ----
  const get = (key: string) => settings.draft[id('birdnet', key)];
  const set = (key: string, value: unknown) => (settings.draft[id('birdnet', key)] = value);
  const str = (key: string) => (get(key) ?? '') as string;
  const slash = (p: string) => p.replace(/\\/g, '/');
  const same = (a: string, b: string) => slash(a).replace(/\/+$/, '').toLowerCase() === slash(b).replace(/\/+$/, '').toLowerCase();

  // ---- which model the draft uses ----
  const isDefault = $derived(!!info && same(str('model_dir'), info.dir) && str('classifier_name') === info.name);
  let wantDefault = $state(false); // chosen, but not downloaded yet

  // BirdNET+ V3.0 (developer preview): one folder, a file per precision
  const v3List = $derived(info?.v3_models ?? []);
  const v3Current = $derived(
    info && same(str('model_dir'), info.v3_dir) ? v3List.find((m) => m.classifier_name === str('classifier_name')) : undefined
  );
  const isV3 = $derived(!!v3Current);
  let wantV3 = $state(false);        // chosen, but not downloaded yet
  let v3Pick = $state('fp16_pruned'); // the precision shown in the picker
  const v3Entry = $derived(v3List.find((m) => m.precision === (isV3 ? v3Current!.precision : v3Pick)));
  const mode = $derived(isV3 || wantV3 ? 'v3' : isDefault || wantDefault ? 'default' : 'custom');

  const lang = $derived.by(() => {
    const labels = slash(str('labels_file'));
    const m = labels.match(/\/labels\/([^/]+)\.txt$/);
    return m ? m[1] : 'en_us';
  });

  function applyDefault(code = 'en_us') {
    if (!info) return;
    set('model_dir', slash(info.dir));
    set('classifier_name', info.name);
    set('labels_file', `${slash(info.labels_dir)}/${info.languages.includes(code) ? code : (info.languages[0] ?? 'en_us')}.txt`);
    wantDefault = false;
    wantV3 = false;
  }

  // BirdNET+ V3.0: pamline writes <name>_Labels.txt next to the model, which is where it looks by default.
  function applyV3(precision: string) {
    const entry = v3List.find((m) => m.precision === precision);
    if (!info || !entry?.downloaded) return;
    set('model_dir', slash(info.v3_dir));
    set('classifier_name', entry.classifier_name);
    set('labels_file', null);
    v3Pick = precision;
    wantV3 = false;
    wantDefault = false;
  }

  // Back to the user's own classifier: what the saved settings had, if that was not one of the app's models.
  function applyCustom() {
    const saved = (k: string) => f?.settings.find((s) => s.section === 'birdnet' && s.key === k)?.value as string | undefined;
    const savedDir = saved('model_dir');
    const usable = !!savedDir && !(info && (same(savedDir, info.dir) || same(savedDir, info.v3_dir)));
    set('model_dir', usable ? savedDir : 'models/custom_classifier');
    set('classifier_name', usable ? (saved('classifier_name') ?? 'CustomClassifier') : 'CustomClassifier');
    set('labels_file', null);
    wantDefault = false;
    wantV3 = false;
  }

  const choice = {
    get value() { return mode as 'default' | 'v3' | 'custom'; },
    set value(v: 'default' | 'v3' | 'custom') {
      if (v === 'default') { wantV3 = false; if (info?.downloaded) applyDefault(lang); else wantDefault = true; }
      else if (v === 'v3') {
        wantDefault = false;
        const entry = v3List.find((m) => m.precision === v3Pick);
        if (entry?.downloaded) applyV3(v3Pick); else wantV3 = true;
      } else applyCustom();
    }
  };

  // a finished download selects the model that was downloaded
  let seen = model.finished;
  $effect(() => {
    if (model.finished === seen) return;
    seen = model.finished;
    if (model.finishedWhat.startsWith('birdnet_v3.0:')) applyV3(model.finishedWhat.split(':')[1]);
    else applyDefault();
  });

  async function chooseModel() {
    const p = await pickFile(t('settings.modelFile'), 'BirdNET model', ['tflite']);
    if (!p) return;
    const path = slash(p);
    const cut = path.lastIndexOf('/');
    set('model_dir', path.slice(0, cut));
    set('classifier_name', path.slice(cut + 1).replace(/\.tflite$/i, ''));
    set('labels_file', null);
  }

  // ---- download progress ----
  const mb = (b: number) => (b / 1024 / 1024).toFixed(b > 1e8 ? 0 : 1);
  const percent = $derived(model.total ? (model.done / model.total) * 100 : 0);

  // species-list languages by their own names ("English (US)", "Deutsch")
  const langName = (code: string) => {
    const tag = code.replace('_', '-');
    try {
      const own = new Intl.DisplayNames([tag], { type: 'language' }).of(tag);
      return own && own.toLowerCase() !== tag.toLowerCase() ? `${own} (${code})` : code;
    } catch {
      return code;
    }
  };
</script>

<Card title={t('project.model')} hint={t('settings.modelHint')}>
  <Pills label={t('project.model')} bind:value={choice.value}
    options={[{ value: 'default', label: t('model.default') }, { value: 'v3', label: t('model.v3') }, { value: 'custom', label: t('model.custom') }]} />

  {#if mode === 'default'}
    <p class="muted">{t('model.defaultAbout')}</p>

    {#if info?.downloaded}
      <div class="row">
        <Badge palette="mint">{t('model.ready', { version: info.version, n: (info.n_species ?? 0).toLocaleString() })}</Badge>
        <Button variant="ghost" size="sm" onclick={() => showFolder(info.model_file)}>{t('model.showFolder')}</Button>
      </div>
      {#if info.languages.length > 1}
        <label class="sub" for="s-lang">{t('model.language')}</label>
        <select id="s-lang" class="input" value={lang} disabled={!isDefault}
          onchange={(e) => applyDefault(e.currentTarget.value)}>
          {#each info.languages as code (code)}<option value={code}>{langName(code)}</option>{/each}
        </select>
      {/if}
    {:else if model.downloading}
      <ProgressBar percent={model.phase === 'extract' ? 100 : percent} label={t('model.downloading')} />
      <div class="row">
        <span class="muted">
          {model.phase === 'extract' ? t('model.unpacking') : t('model.downloadingOf', { done: mb(model.done), total: mb(model.total) })}
        </span>
        <Button size="sm" onclick={stopModelDownload}>{t('model.cancel')}</Button>
      </div>
    {:else}
      <div class="row">
        <Button variant="primary" onclick={() => downloadModel(project.folder)} disabled={!project.folder}>
          {model.message ? t('model.again') : t('model.download')}
        </Button>
        <span class="muted">{t('model.downloadSize')}</span>
      </div>
      {#if model.message}<p class="problem">{model.message}</p>{/if}
    {/if}
    <p class="muted small">{t('model.license')}</p>
  {:else if mode === 'v3'}
    <p class="muted">{t('model.v3About')}</p>

    <label class="sub" for="s-v3p">{t('model.v3Precision')}</label>
    <select id="s-v3p" class="input" value={isV3 ? v3Current?.precision : v3Pick} disabled={model.downloading}
      onchange={(e) => { v3Pick = e.currentTarget.value; if (v3List.find((m) => m.precision === v3Pick)?.downloaded) applyV3(v3Pick); }}>
      {#each v3List as m (m.precision)}
        <option value={m.precision}>{t(`model.v3Precisions.${m.precision}`, { size: Math.round(m.size_mb) })}{m.downloaded ? ` · ${t('model.v3Have')}` : ''}</option>
      {/each}
    </select>

    {#if v3Entry?.downloaded}
      <div class="row">
        <Badge palette="mint">{t('model.v3Ready', { n: (v3Entry.n_species ?? 0).toLocaleString() })}</Badge>
        {#if info}<Button variant="ghost" size="sm" onclick={() => showFolder(info.v3_dir)}>{t('model.showFolder')}</Button>{/if}
        {#if !isV3}<Button size="sm" onclick={() => applyV3(v3Entry.precision)}>{t('model.v3Use')}</Button>{/if}
      </div>
    {:else if model.downloading}
      <ProgressBar percent={model.phase === 'verify' ? 100 : Math.min(99, percent)} indeterminate={model.phase === 'verify'}
        label={t('model.downloading')} />
      <div class="row">
        <span class="muted">
          {model.phase === 'verify' ? t('model.v3Checking') : t('model.downloadingOf', { done: mb(model.done), total: mb(model.total) })}
        </span>
        <Button size="sm" onclick={stopModelDownload}>{t('model.cancel')}</Button>
      </div>
    {:else if v3Entry}
      <div class="row">
        <Button variant="primary" onclick={() => downloadModel(project.folder, 'birdnet_v3.0', v3Entry.precision)} disabled={!project.folder}>
          {model.message ? t('model.again') : t('model.download')}
        </Button>
        <span class="muted">{t('model.v3Size', { size: Math.round(v3Entry.size_mb) })}</span>
      </div>
      {#if model.message}<p class="problem">{model.message}</p>{/if}
    {/if}
    <p class="muted small">{t('model.v3Note')}</p>
  {:else}
    <div class="row">
      <div class="file">
        <span class="mono">{str('classifier_name') || '–'}.tflite</span>
        <span class="muted small">{str('model_dir')}</span>
      </div>
      <Button onclick={chooseModel}>{t('settings.chooseModel')}</Button>
    </div>
    {#if f?.model_found && f?.labels_found}
      <Badge palette="mint">{t('settings.modelReady', { n: f.n_labels ?? 0 })}</Badge>
    {:else}
      <Badge palette="peach">{t('settings.modelNotFound')}</Badge>
    {/if}
  {/if}

  <label class="sub" for="s-run">{t('settings.runName')}</label>
  <input id="s-run" class="input" value={str('run_id')}
    oninput={(e) => set('run_id', e.currentTarget.value)} />
</Card>

<style>
  .row { display: flex; gap: var(--space-2); align-items: center; flex-wrap: wrap; }
  .file { flex: 1; min-width: 0; display: flex; flex-direction: column; min-height: var(--control-height); justify-content: center;
    padding: 0 var(--space-3); border-radius: var(--radius-md); background: var(--soft); }
  .muted { margin: 0; font-size: var(--text-sm); color: var(--muted); }
  .small { font-size: var(--text-xs); overflow: hidden; text-overflow: ellipsis; }
  .sub { font-size: var(--text-sm); color: var(--muted); margin-top: var(--space-1); }
  .problem { margin: 0; color: var(--rose-ink); font-weight: var(--weight-semibold); font-size: var(--text-sm); white-space: pre-wrap; }
</style>
