<script lang="ts">
	import { t } from '$lib/i18n/index.svelte';
	import { fmtDate, fmtNumber } from '$lib/i18n/format';
	import { api, unwrap, imageUrl, errorText, type Schemas } from '$lib/api/client';
	import StatusBadge from '$lib/components/ui/status-badge.svelte';
	import { seasonStatuses, episodeStatus } from '$lib/status';
	import ChevronIcon from '@lucide/svelte/icons/chevron-down';

	let {
		tmdbId,
		seasons,
		numberingDiffers = false,
	}: {
		tmdbId: number;
		seasons: Schemas['Season'][];
		/** Sonarr (TVDB) splits the show differently from TMDB. */
		numberingDiffers?: boolean;
	} = $props();

	let openSeason = $state<number | null>(null);
	let episodes = $state<Record<number, Schemas['Episode'][]>>({});
	/** Seasons listed by TheTVDB: its terms ask for a credit with a link. */
	let fromTvdb = $state<Record<number, boolean>>({});
	let loading = $state<number | null>(null);
	let error = $state<string | null>(null);

	async function toggle(n: number) {
		if (openSeason === n) {
			openSeason = null;
			return;
		}
		openSeason = n;
		if (episodes[n]) return;
		loading = n;
		error = null;
		try {
			const s = await unwrap(api.GET('/media/tv/{id}/seasons/{season}', { params: { path: { id: tmdbId, season: n } } }));
			episodes = { ...episodes, [n]: s.episodes };
			fromTvdb = { ...fromTvdb, [n]: s.source === 'tvdb' };
		} catch (e) {
			error = errorText(e);
		} finally {
			loading = null;
		}
	}

	const date = (d?: string) => fmtDate(d);
</script>

{#if numberingDiffers}<p class="mb-2 text-xs text-muted-foreground">{t('seasons.numbering_note')}</p>{/if}
<ul class="grid gap-1.5 text-sm">
	{#each seasons as s (s.number)}
		<li class="overflow-hidden rounded-lg border border-border">
			<button
				type="button"
				class="flex w-full cursor-pointer items-center justify-between gap-3 px-3 py-2.5 text-left hover:bg-accent"
				aria-expanded={openSeason === s.number}
				onclick={() => toggle(s.number)}
			>
				<span class="font-medium">{s.name || t('seasons.season', { n: s.number })}</span>
				<span class="flex items-center gap-2 text-muted-foreground">
					{#each seasonStatuses(s) as st (st)}
						<StatusBadge status={st}>{t(`state.${st}` as 'state.available')}</StatusBadge>
					{/each}
					{#if s.episodeCount > 0}{t('seasons.episodes', { count: s.episodeCount })}{/if}{#if s.airDate}{#if s.episodeCount > 0}&nbsp;· {/if}{s.airDate.slice(0, 4)}{/if}
					<ChevronIcon class="size-4 transition-transform {openSeason === s.number ? 'rotate-180' : ''}" />
				</span>
			</button>
			{#if openSeason === s.number}
				<div class="border-t border-border bg-muted/30 px-3 py-2">
					{#if loading === s.number}
						<p class="py-2 text-muted-foreground">{t('seasons.loading')}</p>
					{:else if error}
						<p class="py-2 text-destructive">{error}</p>
					{:else if !episodes[s.number]?.length}
						<p class="py-2 text-muted-foreground">{t('seasons.no_episodes')}</p>
					{:else}
						<ol class="grid gap-3">
							{#each episodes[s.number] ?? [] as e (e.number)}
								{@const still = imageUrl(e.stillPath, 'w300')}
								<li class="flex gap-3">
									<div class="relative aspect-video w-36 shrink-0 overflow-hidden rounded-md bg-muted sm:w-48">
										{#if still}
											<img src={still} alt="" class="h-full w-full object-cover" loading="lazy" />
										{:else}
											<div class="flex h-full w-full items-center justify-center text-xs text-muted-foreground">{t('seasons.no_preview')}</div>
										{/if}
										<span class="absolute bottom-1 left-1 rounded bg-black/70 px-1.5 py-0.5 text-[11px] font-semibold text-white">E{e.number}</span>
									</div>
									<div class="min-w-0 py-0.5">
										<p class="font-medium leading-snug">
											{e.name}
											{#if episodeStatus(e.state)}
												{@const st = episodeStatus(e.state)!}
												<StatusBadge status={st} class="ml-1 align-middle">{t(`state.${st}` as 'state.available')}</StatusBadge>
											{/if}
										</p>
										<p class="text-xs text-muted-foreground">
											{date(e.airDate)}{#if e.runtimeMinutes} · {t('time.min', { count: e.runtimeMinutes })}{/if}{#if e.voteAverage} · ★ {e.voteAverage.toFixed(1)}{/if}{#if e.imdbRating}<span title={e.imdbVotes ? t('ratings.votes', { count: fmtNumber(e.imdbVotes) }) : 'IMDb'}> · IMDb {e.imdbRating.toFixed(1)}</span>{/if}
										</p>
										{#if e.overview}<p class="mt-1 line-clamp-3 text-xs text-muted-foreground">{e.overview}</p>{/if}
									</div>
								</li>
							{/each}
						</ol>
						{#if fromTvdb[s.number]}
							<p class="mt-3 text-xs text-muted-foreground">
								<a class="underline hover:text-foreground" href="https://thetvdb.com" target="_blank" rel="noreferrer">{t('seasons.tvdb_credit')}</a>
							</p>
						{/if}
					{/if}
				</div>
			{/if}
		</li>
	{/each}
</ul>
