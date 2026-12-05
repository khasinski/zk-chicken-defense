# Zero-K Chicken Defense

Mod (mutator) do [Zero-K](https://zero-k.info) zmieniający tryb kurczaków pod grę defensywną w co-opie:

- nory tylko w wybranej strefie (boks startowy 2, druga strona mapy albo jak w oryginale), bez kary za siedzenie w bazie;
- rzadsze, ale większe fale, podgląd składu następnej fali, co 5. fala elitarna;
- opcjonalne skalowanie fal od wartości Waszej armii (`chicken_armyscale`), z doborem kontr;
- pięć typów królowej (Classic, Brood Mother, Twin Queens, Burrowing Queen, Siege Queen) z szałem przy 66% i 33% życia i życiem dopasowanym do armii.

Wymaga gry `Zero-K v1.14.10.3` i silnika `2026.07.04`. Pełny opis opcji jest w `ModOptions.lua` (sekcja „Chicken Defense additions”).

## Struktura

```
zk-chicken-defense.sdd/        mod w postaci katalogu (silnik czyta go bezpośrednio)
  modinfo.lua                  nazwa i wersja; zależność od Zero-K v1.14.10.3
  ModOptions.lua               opcje bitwy (kopia z Zero-K + nasze opcje chicken_*)
  LuaAI.lua                    lista botów Chicken
  LuaRules/Configs/spawn_defs.lua      ustawienia fal, królowych, skalowania
  LuaRules/Gadgets/unit_spawner.lua    logika kurczaków (synced!)
  LuaRules/Gadgets/game_sudden_death.lua
  LuaUI/Widgets/gui_chili_chicken.lua          panel kurczaków
  LuaUI/Widgets/gui_chicken_wave_preview.lua   strefa nor, znacznik królowej, napisy ELITE
build.sh                       pakuje mod do dist/zk-chicken-defense-<wersja>.sdz
sdp_extract.py                 wyciąga pliki z paczki rapid Zero-K (do porównań z oryginałem)
```

Pliki w `zk-chicken-defense.sdd` nadpisują pliki Zero-K o tej samej ścieżce. Oryginały są w
[ZeroK-RTS/Zero-K](https://github.com/ZeroK-RTS/Zero-K) (wersja v1.14.10.3), więc przy zmianach warto porównać z nimi.

## Jak testować zmiany

1. Sklonuj repo i podlinkuj (albo skopiuj) katalog `zk-chicken-defense.sdd` do folderu `games` w katalogu danych Zero-K.
   Nazwa katalogu musi kończyć się na `.sdd`. Usuń wtedy z `games` plik `.sdz` z tą samą wersją, żeby silnik nie widział dwóch kopii.
2. Uruchom grę z botem Chicken przez Skirmish w lobby (gra „Zero-K Chicken Defense”). Bot **Chicken: Custom** pozwala ustawić
   np. `queentime` i `graceperiod`, żeby szybko dojść do królowej.
3. Błędy Lua lądują w `infolog.txt` w katalogu danych.

Kod w `LuaRules/Gadgets` po części `if (gadgetHandler:IsSyncedCode())` musi być deterministyczny: ten sam wynik u wszystkich graczy.
Nie używaj tam czasu systemowego, danych z UI ani niczego, co zależy od konkretnego gracza (`math.random` w synced jest bezpieczne:
silnik podmienia go na wspólny generator). Inaczej gra wieloosobowa się rozjedzie (desync).

## Wydanie nowej wersji

1. Podbij `version` w `zk-chicken-defense.sdd/modinfo.lua` (wszyscy gracze muszą mieć dokładnie ten sam plik, więc każda zmiana = nowa wersja).
2. `./build.sh`, plik trafia do `dist/`.
3. Wydanie na GitHubie z plikiem `.sdz`; na serwer wgrywa go właściciel serwera.

## Licencja

GNU GPL v2 lub nowsza (jak Zero-K, z którego pochodzi większość kodu); patrz `LICENSE`.
