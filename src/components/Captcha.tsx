import React from 'react';
import { View } from 'react-native';
import { WebView } from 'react-native-webview';
import { TURNSTILE_SITE_KEY, WEB_URL } from '../lib/config';
import { useSettings } from '../providers/SettingsProvider';

/** Stránka s widgetem Turnstile; token pošle zpět aplikaci. */
const html = (key: string, lang: string, theme: string) => `<!doctype html><html><head>
<meta name="viewport" content="width=device-width,initial-scale=1">
<script src="https://challenges.cloudflare.com/turnstile/v0/api.js?onload=ready&render=explicit" async defer></script>
<style>html,body{margin:0;background:transparent;display:flex;justify-content:center}</style></head><body>
<div id="c"></div>
<script>
function send(t){window.ReactNativeWebView.postMessage(t||'')}
function ready(){turnstile.render('#c',{sitekey:${JSON.stringify(key)},language:${JSON.stringify(lang)},theme:${JSON.stringify(theme)},
callback:send,'expired-callback':function(){send('')},'error-callback':function(){send('')}})}
</script></body></html>`;

/**
 * Ochrana proti robotům (Cloudflare Turnstile). Bez nastaveného klíče se nic nezobrazí a onToken se nevolá.
 * Mobilní aplikace: widget ve WebView s adresou webu aplikace (musí být povolená v nastavení Turnstile).
 */
export function Captcha({ onToken }: { onToken: (token: string | null) => void }) {
  const { settings, isDark } = useSettings();
  if (!TURNSTILE_SITE_KEY) return null;
  return (
    <View style={{ height: 70, alignSelf: 'stretch' }}>
      <WebView
        originWhitelist={['*']}
        source={{ html: html(TURNSTILE_SITE_KEY, settings.lang, isDark ? 'dark' : 'light'), baseUrl: WEB_URL }}
        onMessage={(e) => onToken(e.nativeEvent.data || null)}
        style={{ backgroundColor: 'transparent' }}
        scrollEnabled={false}
        javaScriptEnabled
      />
    </View>
  );
}

export const captchaRequired = !!TURNSTILE_SITE_KEY;
