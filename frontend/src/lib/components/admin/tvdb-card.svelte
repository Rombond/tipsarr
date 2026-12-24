<script lang="ts">
	import { t } from '$lib/i18n/index.svelte';
	import { api, unwrap, errorText } from '$lib/api/client';
	import { admin } from '$lib/stores/admin-settings.svelte';
	import { toast } from '$lib/toast.svelte';
	import { Card, CardContent, CardHeader, CardTitle, CardDescription } from '$lib/components/ui/card';
	import { Input } from '$lib/components/ui/input';
	import { Button } from '$lib/components/ui/button';

	let key = $state('');
	let saving = $state(false);
	const configured = $derived(admin.settings?.tvdbConfigured ?? false);

	async function put(value: string) {
		saving = true;
		try {
			admin.settings = await unwrap(api.PUT('/admin/settings', { body: { tvdbApiKey: value } }));
			key = '';
			// Removing the saved key leaves the one from the environment, if any.
			toast.success(!value && admin.settings.tvdbConfigured ? t('settings.tvdb_env') : t('common.saved'));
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
		<CardTitle>{t('settings.tvdb_title')}</CardTitle>
		<CardDescription>
			{t('settings.tvdb_desc')}
			{#if configured}{t('settings.tvdb_on')}{/if}
			<a class="underline hover:text-foreground" href="https://www.thetvdb.com/api-information" target="_blank" rel="noreferrer">{t('settings.tvdb_get')}</a>
		</CardDescription>
	</CardHeader>
	<CardContent>
		<form class="flex flex-wrap gap-2" onsubmit={submit}>
			<Input class="min-w-0 flex-1" placeholder={t('settings.tvdb_placeholder')} aria-label={t('settings.tvdb_placeholder')} bind:value={key} autocomplete="off" />
			<Button type="submit" disabled={saving || !key.trim()}>{saving ? t('common.saving') : t('common.save')}</Button>
			{#if configured}
				<Button type="button" variant="outline" disabled={saving} onclick={() => put('')}>{t('common.remove')}</Button>
			{/if}
		</form>
	</CardContent>
</Card>
