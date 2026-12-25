<script lang="ts">
	import { t } from '$lib/i18n/index.svelte';
	import { api, unwrap, errorText } from '$lib/api/client';
	import { admin } from '$lib/stores/admin-settings.svelte';
	import { toast } from '$lib/toast.svelte';
	import { Card, CardContent, CardHeader, CardTitle, CardDescription } from '$lib/components/ui/card';
	import { Input } from '$lib/components/ui/input';
	import { Button } from '$lib/components/ui/button';
	import { Badge } from '$lib/components/ui/badge';

	let key = $state('');
	let saving = $state(false);
	const configured = $derived(admin.settings?.tvdbKeyConfigured ?? false);
	const status = $derived(admin.settings?.tvdbStatus ?? 'ok');

	async function put(value: string) {
		saving = true;
		try {
			admin.settings = await unwrap(api.PUT('/admin/settings', { body: { tvdbApiKey: value } }));
			key = '';
			// Removing the saved key leaves the one from the environment, if any.
			toast.success(!value && admin.settings.tvdbKeyConfigured ? t('settings.tvdb_env') : t('common.saved'));
		} catch (err) {
			toast.error(errorText(err));
		} finally {
			saving = false;
		}
	}

	function submit(e: SubmitEvent) {
		e.preventDefault();
		if (key.trim()) void put(key.trim());
	}
</script>

<Card>
	<CardHeader>
		<CardTitle class="flex items-center justify-between gap-3">
			{t('settings.tvdb_title')}
			{#if status === 'refused'}
				<Badge variant="destructive">{t('settings.tvdb_refused')}</Badge>
			{:else if status === 'unreachable'}
				<Badge variant="outline">{t('settings.tvdb_unreachable')}</Badge>
			{:else if status === 'off'}
				<Badge variant="outline">{t('settings.tvdb_off')}</Badge>
			{:else}
				<Badge>{t('settings.tvdb_ok')}</Badge>
			{/if}
		</CardTitle>
		<CardDescription>
			{t('settings.tvdb_desc')}
			{#if configured}{t('settings.tvdb_on')}{/if}
		</CardDescription>
	</CardHeader>
	<CardContent class="grid gap-3">
		{#if status === 'refused'}
			<p class="text-sm">{t('settings.tvdb_refused_hint')}</p>
		{:else if status === 'unreachable'}
			<p class="text-sm text-muted-foreground">{t('settings.tvdb_unreachable_hint')}</p>
		{/if}
		<form class="flex flex-wrap gap-2" onsubmit={submit}>
			<Input class="min-w-0 flex-1" placeholder={t('settings.tvdb_placeholder')} aria-label={t('settings.tvdb_placeholder')} bind:value={key} autocomplete="off" />
			<Button type="submit" disabled={saving || !key.trim()}>{saving ? t('common.saving') : t('common.save')}</Button>
			{#if configured}
				<Button type="button" variant="outline" disabled={saving} onclick={() => put('')}>{t('common.remove')}</Button>
			{/if}
		</form>
	</CardContent>
</Card>
