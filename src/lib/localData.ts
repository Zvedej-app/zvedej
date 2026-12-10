import AsyncStorage from '@react-native-async-storage/async-storage';

/**
 * Smaže z tohoto zařízení všechna data přihlášeného uživatele (tréninky, rozpracovaný trénink,
 * neodeslané změny, regenerace, příznaky průvodce). Volá se při odhlášení a smazání účtu,
 * aby je na sdíleném nebo půjčeném telefonu neviděl další člověk. Na serveru data zůstávají.
 */
export async function clearLocalUserData(userId: string | null | undefined) {
  if (!userId) return;
  try {
    const keys = await AsyncStorage.getAllKeys();
    const mine = keys.filter((k) => k.startsWith('zvedej:') && k.includes(userId));
    if (mine.length) await AsyncStorage.multiRemove(mine);
  } catch {
    // úklid je doplněk – odhlášení nesmí selhat kvůli úložišti
  }
}
