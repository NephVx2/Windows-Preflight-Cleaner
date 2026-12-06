# Windows-Preflight-Cleaner

🇬🇧 [English version](README.md)

Script PowerShell autonome de maintenance pour Windows 11. Nettoie en toute sécurité 40+ caches système/applicatifs, journaux, fichiers temporaires et WinSxS via DISM, vide le cache DNS et la corbeille. Livré avec mode simulation, self-test à 24 vérifications, groupes en opt-in pour les cibles sensibles, codes de sortie et rapports HTML/JSON pour un déploiement multi-machines.

> Aucune suppression à l'aveugle. Un garde-fou de chemin par liste blanche rejette les cibles dangereuses et tout dossier contenant une junction/un lien symbolique, le mode simulation prévisualise exactement ce qui se passerait avant d'agir, les cibles pouvant contenir des données utilisateur sont en opt-in, et les fichiers verrouillés sont signalés honnêtement plutôt que masqués silencieusement.

---

## Sommaire

- [Présentation](#présentation)
- [Captures d'écran](#captures-décran)
- [Ce que le script nettoie](#ce-que-le-script-nettoie)
- [Cibles en opt-in](#cibles-en-opt-in)
- [Ce que le script ne touche pas](#ce-que-le-script-ne-touche-pas)
- [Prérequis](#prérequis)
- [Premier lancement](#premier-lancement-pas-à-pas)
- [Raccourci bureau](#raccourci-bureau)
- [Paramètres](#paramètres)
- [Codes de sortie](#codes-de-sortie)
- [Rapports générés](#rapports-générés)
- [Déploiement multi-machines](#déploiement-multi-machines)
- [Dépannage](#dépannage)

---

## Présentation

`Windows-Preflight-Cleaner.ps1` nettoie les caches système et applicatifs, les journaux obsolètes, les fichiers temporaires multi-utilisateurs et les composants Windows (WinSxS via DISM) sur une machine Windows 11.

À chaque exécution, il :

- traite **36 cibles de nettoyage fixes** + 3 cibles Steam (si Steam est détecté), regroupées en catégories, + des cibles dynamiques (profils LibreWolf détectés, autres comptes Windows présents sur la machine, et profils WebView2 par application si activé) — certaines sont [en opt-in](#cibles-en-opt-in) ;
- vide le cache DNS et la corbeille (mesurée avant/après, filtrable avec `-SkipTargets`) ;
- exécute un nettoyage des composants Windows via DISM (`StartComponentCleanup`, avec `/ResetBase` en option), jugé sur son code de sortie ;
- génère un **rapport HTML** (tableau de bord sombre), un **export JSON** complet, un **export CSV** d'historique et une **baseline JSON** pour calculer un delta par rapport à l'exécution précédente ;
- purge automatiquement les anciens rapports au-delà d'un délai configurable.

Conçu pour tourner aussi bien en interactif (poste de travail) qu'en silencieux (tâche planifiée, déploiement multi-machines).

> **v5.3.0** — le script a été renommé de `Nettoyage-Windows11-v5_2.ps1` vers `Windows-Preflight-Cleaner.ps1` et intégralement traduit en anglais (sortie console, rapport HTML, les 46 noms de cibles). Il ne parse jamais de sortie de commande localisée (robocopy/DISM tournent en mode binaire silencieux), donc il fonctionne à l'identique sur une machine Windows en français ou en anglais. Tout le formatage numérique (Go/pourcentage) utilise désormais un point décimal invariant, indépendant de la langue du système.

> **v5.4.0** — release de sécurité et de fiabilité issue d'un audit complet. `robocopy /MIR` est désormais protégé contre les junctions/liens symboliques de répertoire (il supprimerait sinon les fichiers de leur destination), le garde-fou de chemin est une liste blanche, `-OnlyTargets`/`-SkipTargets` gouvernent aussi DNS Cache, Recycle Bin, DISM et Restore Point, les résultats de DISM / de la corbeille / du point de restauration sont vérifiés au lieu d'être supposés, et les cibles pouvant contenir des données utilisateur ou des diagnostics sont désormais **en opt-in**. Voir les [notes de version v5.4.0](https://github.com/NephVx2/Windows-Preflight-Cleaner/releases/tag/v5.4.0) pour la liste complète, y compris les changements de comportement à vérifier avant de mettre à jour une tâche planifiée.

---

## Captures d'écran

<p align="center">
  <img src="https://raw.githubusercontent.com/NephVx2/Windows-Preflight-Cleaner/main/screenshots/01_console-run-start.png" width="49%">
  <img src="https://raw.githubusercontent.com/NephVx2/Windows-Preflight-Cleaner/main/screenshots/06_html-report-dasboard.png" width="49%">
</p>

À gauche : un run console normal. À droite : l'en-tête du rapport HTML (tuiles de synthèse, barre d'usage disque, tendance sur les derniers runs).

Note : l'interface du script (console et rapport HTML) est entièrement en anglais depuis la traduction v5.3.0, y compris sur une machine Windows en français — ce README reste en français mais les captures ci-dessous montrent le texte réel affiché à l'écran.

D'autres captures (les deux runs console, un second run sur une machine déjà propre, et le détail complet du rapport HTML section par section) sont disponibles dans le dossier [`screenshots/`](https://github.com/NephVx2/Windows-Preflight-Cleaner/tree/main/screenshots).

---

## Ce que le script nettoie

Les cibles marquées **opt-in** ci-dessous sont ignorées par défaut (voir [Cibles en opt-in](#cibles-en-opt-in)). Les cibles d'une application actuellement ouverte sont ignorées aussi (voir [Dépannage](#dépannage)).

<details>
<summary><strong>Windows Update</strong></summary>

| Cible | Chemin |
|---|---|
| Windows Update | `C:\Windows\SoftwareDistribution\Download` |

Le service `wuauserv` est arrêté le temps du nettoyage, puis redémarré **uniquement s'il tournait avant**. La cible est ignorée pendant qu'un servicing Windows (`TiWorker.exe`) est en cours.
</details>

<details>
<summary><strong>Temporaires et caches système</strong></summary>

| Cible | Chemin |
|---|---|
| User Temp | `%TEMP%` |
| Windows Temp | `C:\Windows\Temp` |
| DirectX Cache | `%LOCALAPPDATA%\D3DSCache` |
| Delivery Optimization | `C:\Windows\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache` |
| Explorer Thumbnails | `%LOCALAPPDATA%\Microsoft\Windows\Explorer` |
| WER ReportArchive | `C:\ProgramData\Microsoft\Windows\WER\ReportArchive` |
| WER ReportQueue | `C:\ProgramData\Microsoft\Windows\WER\ReportQueue` |
| WER Temp | `%LOCALAPPDATA%\Microsoft\Windows\WER\Temp` |
| CrashDumps | `%LOCALAPPDATA%\CrashDumps` |

**Opt-in :** DirectX Cache (`-IncludeShaderCaches`), Explorer Thumbnails (`-IncludeShellCaches`). Windows Temp est ignoré pendant un servicing Windows.
</details>

<details>
<summary><strong>Journaux</strong></summary>

| Cible | Chemin |
|---|---|
| WindowsUpdate Logs | `C:\Windows\Logs\WindowsUpdate` |
| CBS Logs | `C:\Windows\Logs\CBS` |
| DISM Logs | `C:\Windows\Logs\DISM` |
| Panther Setup Logs | `C:\Windows\Panther` |

**Opt-in** (`-IncludeDiagnosticLogs`) : ces journaux expliquent les échecs de mise à jour et les erreurs de servicing. Les journaux CBS, DISM et WindowsUpdate sont aussi ignorés pendant un servicing Windows (ils sont ouverts et en cours d'écriture).
</details>

<details>
<summary><strong>Prefetch et dumps mémoire</strong></summary>

| Cible | Chemin |
|---|---|
| Prefetch | `C:\Windows\Prefetch` |
| Memory Dumps (Minidump) | `C:\Windows\Minidump` |
| MEMORY.DMP | `C:\Windows\MEMORY.DMP` |

**Prefetch est en opt-in** (`-IncludePrefetch`) : il est souvent déjà désactivé (le script indique alors `EnablePrefetcher=0`), et le vider ralentit les prochains démarrages et lancements d'applications sur un lecteur système non SSD (le script avertit). Les dumps mémoire sont nettoyés par défaut.
</details>

<details>
<summary><strong>Caches système unitaires</strong></summary>

| Cible | Chemin |
|---|---|
| IconCache.db | `%LOCALAPPDATA%\IconCache.db` |
| FNTCACHE.DAT | `C:\Windows\System32\FNTCACHE.DAT` |

Les deux cibles sont **en opt-in** (`-IncludeShellCaches`). Le service `FontCache` est arrêté le temps du nettoyage, puis redémarré **uniquement s'il tournait avant**.
</details>

<details>
<summary><strong>Outils de développement</strong></summary>

| Cible | Chemin |
|---|---|
| npm Cache | `%APPDATA%\npm-cache` |
| pip Cache | `%LOCALAPPDATA%\pip\Cache` |
| cargo Cache | `%USERPROFILE%\.cargo\registry\cache` |
| VS Code Cache | `%APPDATA%\Code\Cache` |
| VS Code CachedData | `%APPDATA%\Code\CachedData` |
| VS Code Logs | `%APPDATA%\Code\logs` |
| VS Code GPUCache | `%APPDATA%\Code\GPUCache` |

Les cibles VS Code sont ignorées pendant que VS Code est ouvert.
</details>

<details>
<summary><strong>WebView2</strong></summary>

Composant Chromium indépendant d'Edge, utilisé par Widgets, Photos, PC Manager et diverses applications pour le rendu web intégré — cache uniquement, se régénère automatiquement.

**Opt-in** (`-IncludeWebView2`). Les caches WebView2 sont **propres à chaque application** (`<app>\EBWebView\Default\...`), pas dans un dossier partagé unique : le script énumère donc chaque profil `EBWebView` trouvé sous `%LOCALAPPDATA%` et crée une cible par dossier de cache trouvé (le chemin générique `EdgeWebView\User Data` des versions 5.3.x n'existait pas et ne correspondait à rien).

| Cible | Chemin |
|---|---|
| WebView2 Cache [app] | `<app>\EBWebView\Default\Cache` |
| WebView2 Code Cache [app] | `<app>\EBWebView\Default\Code Cache` |
| WebView2 GPUCache [app] | `<app>\EBWebView\Default\GPUCache` |
</details>

<details>
<summary><strong>Historique d'accès récents</strong></summary>

JumpLists du Démarrer/barre des tâches — **opt-in** (`-IncludeJumpLists`). **Attention :** `AutomaticDestinations` stocke aussi vos éléments **épinglés** (épingles de l'Accès rapide, épingles des jump lists de la barre des tâches), perdus quand ces dossiers sont vidés ; Windows ne recrée que les épingles par défaut.

| Cible | Chemin |
|---|---|
| Automatic JumpLists | `%APPDATA%\Microsoft\Windows\Recent\AutomaticDestinations` |
| Custom JumpLists | `%APPDATA%\Microsoft\Windows\Recent\CustomDestinations` |
</details>

<details>
<summary><strong>NVIDIA</strong></summary>

| Cible | Chemin |
|---|---|
| NVIDIA DXCache | `%LOCALAPPDATA%\NVIDIA\DXCache` |
| NVIDIA GLCache | `%LOCALAPPDATA%\NVIDIA\GLCache` |
| NVIDIA OptixCache | `%LOCALAPPDATA%\NVIDIA\OptixCache` |

**Opt-in** (`-IncludeShaderCaches`) : les jeux recompilent les shaders à leur prochain lancement.
</details>

<details>
<summary><strong>Spotify</strong></summary>

| Cible | Chemin |
|---|---|
| Spotify Storage Cache | `%LOCALAPPDATA%\Spotify\Storage` |
| Spotify Data Cache | `%LOCALAPPDATA%\Spotify\Data` |

**Spotify Storage Cache est en opt-in** (`-IncludeOfflineDownloads`) : le dossier Storage contient le cache **et** vos téléchargements hors-ligne. Spotify Data Cache est nettoyé par défaut. Les deux sont ignorés pendant que Spotify est ouvert.
</details>

<details>
<summary><strong>Steam</strong> (conditionnel — traité uniquement si détecté via <code>HKCU:\Software\Valve\Steam</code>)</summary>

| Cible | Chemin |
|---|---|
| Steam AppCache | `<dossier Steam>\appcache` |
| Steam HtmlCache | `%LOCALAPPDATA%\Steam\htmlcache` (ancien emplacement : `<dossier Steam>\htmlcache`) |
| Steam Incomplete Downloads | `<dossier Steam>\steamapps\downloading` |

**Steam Incomplete Downloads est en opt-in** (`-IncludeOfflineDownloads`) : il contient les données de reprise des téléchargements en pause. Toutes les cibles Steam sont ignorées pendant que Steam est ouvert.
</details>

<details>
<summary><strong>Navigateurs</strong></summary>

| Cible | Chemin |
|---|---|
| Brave Cache | `%LOCALAPPDATA%\BraveSoftware\Brave-Browser\User Data\Default\Cache` |
| Brave Code Cache | `%LOCALAPPDATA%\BraveSoftware\Brave-Browser\User Data\Default\Code Cache` |
| Brave GPU Cache | `%LOCALAPPDATA%\BraveSoftware\Brave-Browser\User Data\Default\GPUCache` |
| LibreWolf Cache [profil] | couple Cache/StartupCache généré par profil LibreWolf détecté automatiquement sur la machine (0, 1 ou plusieurs) ; lu sous `%LOCALAPPDATA%\LibreWolf\Profiles\<profil>` |
| LibreWolf StartupCache [profil] | — |

Les cibles Brave et LibreWolf sont ignorées tant que le navigateur a une fenêtre visible (`-ForceRunningApps` lève ce blocage).
</details>

<details>
<summary><strong>Profils temp multi-utilisateurs</strong> (cible dynamique)</summary>

| Cible | Chemin |
|---|---|
| Temp [nom_compte] | `C:\Users\<compte>\AppData\Local\Temp` pour chaque compte Windows présent sur la machine autre que l'utilisateur courant |
</details>

<details>
<summary><strong>Actions hors cibles</strong> (exécutées à chaque run ; seulement simulées en mode <code>-DryRun</code>)</summary>

| Action | Détail |
|---|---|
| Cache DNS | `ipconfig /flushdns` (code de sortie vérifié) |
| Corbeille | vidage complet (tous les lecteurs fixes, utilisateur courant), **mesuré avant/après** : annoncée vidée seulement si elle est réellement vide. Toujours activée par défaut ; la conserver avec `-SkipTargets "Recycle Bin"` |
| Point de restauration système | optionnel, `-CreateRestorePoint` — annoncé créé seulement si un **nouveau point existe ensuite** (sinon `not created` ; le throttle Windows de 1 point/24h pour `MODIFY_SETTINGS` s'applique) |
| DISM StartComponentCleanup | nettoyage des anciennes versions de composants WinSxS, **jugé sur son code de sortie** (0 ou 3010 = succès, autre = échec et code de sortie 1). Ignoré pendant un servicing Windows. Avec `-ResetBase` (option séparée, confirmation interactive requise) : suppression **définitive** des anciennes versions, plus de rollback de mise à jour possible ensuite |

Ces quatre actions sont des cibles nommées (`DNS Cache`, `Recycle Bin`, `Restore Point`, `DISM StartComponentCleanup`) : elles respectent `-SkipTargets` et `-OnlyTargets` comme n'importe quelle cible dossier.
</details>

---

## Cibles en opt-in

Les cibles qui peuvent contenir des **données utilisateur** ou une **valeur de diagnostic**, ou dont le bénéfice est négligeable par rapport au coût, sont ignorées par défaut. La console les liste quand même (`» skipped (opt-in: -Include...)`), donc vous voyez toujours ce qui a été laissé de côté. Activez un groupe avec son switch, tous avec `-IncludeAll`, ou nommez simplement une cible dans `-OnlyTargets` pour la traiter.

| Switch | Cibles | Pourquoi c'est en opt-in |
|---|---|---|
| `-IncludePrefetch` | Prefetch | Souvent déjà désactivé ; le vider ralentit démarrages et lancements sur un lecteur système non SSD (le script avertit) |
| `-IncludeOfflineDownloads` | Spotify Storage Cache, Steam Incomplete Downloads | **Données utilisateur** : titres hors-ligne, téléchargements de jeux en pause |
| `-IncludeJumpLists` | Automatic / Custom JumpLists | Elles stockent vos éléments épinglés |
| `-IncludeDiagnosticLogs` | Journaux CBS, DISM, WindowsUpdate, Panther | Ils expliquent les échecs de mise à jour |
| `-IncludeShaderCaches` | DirectX Cache, caches NVIDIA | Les jeux recompilent les shaders ; gain négligeable |
| `-IncludeShellCaches` | Explorer Thumbnails, IconCache.db, FNTCACHE.DAT | Recréés par Windows en quelques minutes : peu de gain réel |
| `-IncludeWebView2` | Caches WebView2 par application | Nouveau périmètre, énuméré à l'exécution |
| `-IncludeAll` | Tous les groupes ci-dessus | **Inclut les groupes de données utilisateur** (téléchargements hors-ligne, jump lists épinglées) |

Deux autres conditions font ignorer une cible, avec un message qui explique pourquoi :

- **L'application est ouverte** : les caches de Brave, LibreWolf, Spotify, Steam et VS Code sont ignorés tant que l'application a une fenêtre visible (un processus uniquement en arrière-plan ne compte pas). Utilisez `-ForceRunningApps` pour nettoyer quand même.
- **Un servicing Windows est en cours** (`TiWorker.exe`) : le cache de téléchargement Windows Update, `C:\Windows\Temp`, les journaux CBS / DISM / WindowsUpdate et DISM sont ignorés, car ils sont utilisés et les supprimer ferait perdre les diagnostics nécessaires si le servicing échoue.

---

## Ce que le script ne touche pas

- **Aucun document, photo, projet ou fichier utilisateur** — uniquement des caches, journaux et fichiers temporaires régénérés automatiquement par Windows ou les applications concernées. Les seuls groupes pouvant affecter des données utilisateur (`-IncludeOfflineDownloads`, `-IncludeJumpLists`) sont en opt-in et jamais activés par défaut.
- **Aucune donnée de navigateur autre que le cache** — historique, mots de passe, favoris, cookies, sessions ouvertes : non touchés.
- **Le registre Windows n'est jamais modifié.**
- Un garde-fou de sécurité interne (`Test-SafeCleanupPath`) n'accepte que des emplacements locaux et autorisés (les dossiers Windows nettoyés par le script, `%LOCALAPPDATA%`, `%APPDATA%`, `.cargo`, le dossier Steam détecté, le `Temp` des autres comptes) situés à au moins 2 niveaux sous la racine d'un lecteur. Il refuse les racines protégées (votre profil, `AppData`, `ProgramData`, `C:\Windows`, `System32`), les chemins UNC, les segments `..` et un `%TEMP%` redirigé vers votre profil.
- Avant toute suppression, chaque dossier est parcouru **sans suivre les liens** : une cible qui contient une junction ou un lien symbolique de répertoire — ou un dossier impossible à inspecter — est **refusée** (`! SAFETY`). `robocopy /MIR` purgerait sinon *à travers* le lien et supprimerait les fichiers de sa destination.

---

## Prérequis

- Windows 11 (fonctionne aussi sur Windows 10, non testé en priorité).
- PowerShell 5.1 (intégré à Windows) ou PowerShell 7+.
- Droits administrateur. Le script s'auto-élève si lancé depuis une session non-admin (fenêtre UAC).
- `robocopy.exe` et `DISM.exe` présents (intégrés à Windows par défaut).
- Le dossier de rapports doit être inscriptible : `%USERPROFILE%\Desktop\Maintenance_Reports\Windows-Preflight-Cleaner` (créé automatiquement au premier lancement si absent).
- Si le script est signé numériquement (recommandé en environnement `-ExecutionPolicy AllSigned`/`RemoteSigned`) : le certificat de signature doit être approuvé sur la machine cible, sans quoi PowerShell refusera l'exécution.

---

## Premier lancement (pas à pas)

1. Copier `Windows-Preflight-Cleaner.ps1` sur la machine cible (par exemple dans un dossier `C:\Scripts\Maintenance`).

2. Ouvrir un terminal PowerShell — de préférence en tant qu'administrateur. Ce n'est pas obligatoire (le script s'auto-élève tout seul si tu ne le fais pas), mais lancer directement via "Exécuter en tant qu'administrateur" ouvre la fenêtre Windows Terminal moderne plutôt que la console classique (`conhost`), avec un rendu de police plus net et moins de risque de décalage visuel si tu redimensionnes la fenêtre en cours de run (voir [Dépannage](#dépannage)).

   Puis se placer dans le dossier qui contient le script (adapter le chemin ; garder les guillemets s'il contient des espaces) :

   ```powershell
   cd "$HOME\Downloads"
   ```

3. **Débloquer le script** s'il a été téléchargé depuis Internet. Windows marque les fichiers téléchargés, et la politique d'exécution de PowerShell (`RemoteSigned`, par exemple) refuse de lancer un script marqué. Depuis le dossier du script :

   ```powershell
   Unblock-File .\Windows-Preflight-Cleaner.ps1
   ```

   Si PowerShell indique plutôt que l'exécution de scripts est désactivée sur ce système (la politique par défaut de Windows est `Restricted`), autoriser d'abord les scripts pour le compte courant (la modification ne s'applique qu'à ce compte, pas à toute la machine) :

   ```powershell
   Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
   ```

   Toujours bloqué ? Voir le [guide pas à pas](https://github.com/NephVx2/Script-blocked-Look-at-this/blob/main/README_POWERSHELL_FRENCH.md).

4. Vérifier les prérequis système **sans rien nettoyer** :

   ```powershell
   .\Windows-Preflight-Cleaner.ps1 -SelfTest
   ```

   Exécute 24 vérifications automatiques (droits admin, présence de robocopy/DISM, services requis, fonctions internes du script, garde-fou et refus de junction, filtres, relais d'élévation) et affiche PASS/FAIL pour chacune. Le script quitte ensuite sans avoir touché à aucun fichier. Code de sortie attendu : `0` (voir [Codes de sortie](#codes-de-sortie)).

5. Faire une **simulation complète** avant le premier nettoyage réel, pour voir ce qui serait supprimé sans rien supprimer :

   ```powershell
   .\Windows-Preflight-Cleaner.ps1 -DryRun
   ```

   Calcule les gains potentiels par cible, génère un rapport HTML `[MODE SIMULATION]` et n'exécute ni suppression, ni DISM, ni vidage DNS/corbeille. Il n'écrase jamais la baseline de votre dernier run réel. Les cibles en opt-in apparaissent en `» skipped (opt-in: ...)` ; ajoutez `-IncludeAll` pour les simuler aussi.

6. Lire le rapport HTML généré (le script propose de l'ouvrir automatiquement, sauf en mode `-Silent`) pour vérifier que les cibles et les volumes estimés correspondent aux attentes sur cette machine.

7. Lancer le **premier nettoyage réel** :

   ```powershell
   .\Windows-Preflight-Cleaner.ps1
   ```

   Répondre aux invites interactives (ouverture du rapport, confirmation Entrée en fin de run). Le nettoyage complet dure généralement moins de 10 secondes hors DISM (`StartComponentCleanup` peut prendre plusieurs minutes selon l'état du dossier WinSxS).

8. *(Optionnel, pour un déploiement automatisé)* une fois le comportement validé manuellement, planifier le run via le Planificateur de tâches Windows avec `-Silent` (voir [Déploiement multi-machines](#déploiement-multi-machines)).

---

## Raccourci bureau

Pour une machine que tu nettoies à la main de temps en temps, un raccourci bureau est plus rapide que d'ouvrir un terminal à chaque fois.

1. Clic droit sur le Bureau → **Nouveau** → **Raccourci**.
2. Dans **"Entrez l'emplacement de l'élément"**, colle l'une des deux commandes ci-dessous (choisis celle qui correspond à ta version de PowerShell — voir le tableau des options pour le détail de chaque partie), puis **Suivant** → donne-lui un nom → **Terminer**.

| Version de PowerShell | Commande |
|---|---|
| **PowerShell 7+** (`pwsh.exe`, installation séparée) | `pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "C:\chemin\vers\Windows-Preflight-Cleaner.ps1"` |
| **Windows PowerShell 5.1** (`powershell.exe`, intégré à toute installation de Windows, aucune installation requise) | `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\chemin\vers\Windows-Preflight-Cleaner.ps1"` |

Le script fonctionne à l'identique dans les deux cas (son `-SelfTest` vérifie la compatibilité avec les deux éditions) — utilise celle que tu as déjà. En cas de doute, `powershell.exe` est toujours présent et ne demande aucune étape supplémentaire.

**Ce que fait concrètement la commande, option par option :**

| Option | Ce qu'elle fait |
|---|---|
| `pwsh.exe` / `powershell.exe` | Le moteur PowerShell lui-même — PowerShell 7+ ou la version 5.1 native de Windows, selon le cas. |
| `-NoProfile` | Ignore le chargement de ton profil PowerShell personnel (`$PROFILE`) au démarrage. Plus rapide, et évite qu'une fonction/alias/module personnalisé que tu as configuré n'interfère avec l'environnement du script. |
| `-ExecutionPolicy Bypass` | Contourne la politique d'exécution pour **ce seul process** — ça ne modifie pas ta politique système globale. Nécessaire car les scripts téléchargés depuis Internet sont marqués du "Mark of the Web", et la politique courante `RemoteSigned` bloque sinon leur exécution. |
| `-File "..."` | Exécute ce fichier `.ps1` précis, au chemin indiqué. |

Le script se re-élève lui-même (invite UAC) dès qu'il détecte qu'il ne tourne pas en Administrateur, donc rien dans le raccourci lui-même n'a besoin d'une case "Exécuter en tant qu'administrateur" pour *fonctionner*.

**Ceci dit, un simple double-clic ouvre quand même la fenêtre console classique (`conhost`)**, dont le rendu de police est légèrement plus rugueux que la fenêtre Windows Terminal moderne utilisée par le **"Exécuter en tant qu'administrateur"** propre à l'Explorateur — et peut occasionnellement décaler des lignes déjà affichées si tu redimensionnes la fenêtre en cours de run (purement cosmétique, voir [Dépannage](#dépannage)). Si tu préfères le rendu le plus propre dès le départ, fais un clic droit sur le raccourci et choisis **"Exécuter en tant qu'administrateur"** plutôt qu'un double-clic — fonctionnellement identique, juste une fenêtre plus soignée.

---

## Paramètres

| Paramètre | Description |
|---|---|
| `-Silent` | Supprime les invites interactives (confirmation `-ResetBase`, pause Entrée finale) et n'ouvre pas automatiquement le rapport HTML. À utiliser systématiquement pour une tâche planifiée. |
| `-DryRun` | Mode simulation : calcule les gains potentiels sans rien supprimer, sans exécuter DISM, sans vider le cache DNS ni la corbeille. La baseline n'est pas écrasée ; la ligne du CSV d'historique est marquée `DryRunMode=True` et ignorée par la tendance. |
| `-SelfTest` | Vérifie les prérequis et 10 fonctions internes du script (formatage, garde-fou de sécurité, détection de verrouillage, round-trip JSON/CSV, détection LibreWolf/Steam), puis quitte sans nettoyer. 24 vérifications au total (la v5.4.0 ajoute le garde-fou par liste blanche, le `%TEMP%` redirigé, les filtres et l'opt-in, le refus de junction, la purge des rapports, le relais d'élévation, la gestion de stderr natif). |
| `-CreateRestorePoint` | Crée un point de restauration système avant le nettoyage DISM. Soumis au throttle Windows de 1 point/24h pour `MODIFY_SETTINGS` (le résultat est vérifié : un nouveau point de restauration doit exister ensuite, sinon `not created` est signalé — comportement normal de Windows, pas un bug). |
| `-ResetBase` | Ajoute `/ResetBase` au nettoyage DISM : supprime **définitivement** les anciennes versions de composants WinSxS. Plus de rollback de mise à jour possible ensuite. Demande une confirmation interactive, sauf si `-Silent` est utilisé. |
| `-SkipTargets "Nom1","Nom2"` | Liste de noms de cibles à ignorer (noms exacts affichés dans la console ; une liste séparée par des virgules dans une seule valeur est acceptée). Couvre aussi `DNS Cache`, `Recycle Bin`, `DISM StartComponentCleanup` et `Restore Point`. Une faute de frappe ne correspondant à aucune cible réelle déclenche un avertissement explicite en fin de run. |
| `-OnlyTargets "Nom1","Nom2"` | Liste de noms de cibles à traiter exclusivement (toutes les autres sont ignorées, **y compris** `DNS Cache`, `Recycle Bin` et DISM). Nommer une cible en opt-in l'active. Même détection de faute de frappe que `-SkipTargets`. |
| `-RetainReportsDays <nombre>` | Nombre de jours de rétention des rapports HTML/JSON/Transcript avant purge automatique (défaut : `60`). Le CSV d'historique et la baseline JSON ne sont jamais purgés. Utiliser `0` pour désactiver la purge. |
| `-IncludePrefetch` | Opt-in : vide aussi `C:\Windows\Prefetch` (avertit sur un lecteur système non SSD). |
| `-IncludeDiagnosticLogs` | Opt-in : supprime aussi les journaux CBS, DISM, WindowsUpdate et Panther. |
| `-IncludeShaderCaches` | Opt-in : vide aussi les caches de shaders DirectX et NVIDIA. |
| `-IncludeShellCaches` | Opt-in : vide aussi les caches d'icônes/miniatures d'Explorer, `IconCache.db` et `FNTCACHE.DAT`. |
| `-IncludeJumpLists` | Opt-in : vide aussi les jump lists. **Supprime les éléments épinglés.** |
| `-IncludeOfflineDownloads` | Opt-in : vide aussi Spotify Storage (cache **et** téléchargements hors-ligne) et les téléchargements Steam incomplets. **Données utilisateur.** |
| `-IncludeWebView2` | Opt-in : vide aussi les caches WebView2 par application. |
| `-IncludeAll` | Active tous les groupes opt-in ci-dessus, **y compris les groupes de données utilisateur**. |
| `-ForceRunningApps` | Nettoie aussi les caches d'une application actuellement ouverte (Brave, LibreWolf, Spotify, Steam, VS Code). Par défaut, ces cibles sont ignorées. |

**Exemples :**

```powershell
.\Windows-Preflight-Cleaner.ps1 -DryRun
.\Windows-Preflight-Cleaner.ps1 -Silent -SkipTargets "Recycle Bin","Steam AppCache"
.\Windows-Preflight-Cleaner.ps1 -CreateRestorePoint -ResetBase
.\Windows-Preflight-Cleaner.ps1 -RetainReportsDays 30
.\Windows-Preflight-Cleaner.ps1 -IncludeShaderCaches -IncludeWebView2
.\Windows-Preflight-Cleaner.ps1 -DryRun -IncludeAll
```

---

## Codes de sortie

Utile pour intégrer le script à une supervision multi-machines sans avoir à parser le transcript texte.

| Code | Signification |
|---|---|
| `0` | Run complet, rien à signaler |
| `1` | Run complet mais avec des cibles verrouillées/protégées détectées (fichiers en cours d'utilisation au moment du nettoyage), une cible refusée par le garde-fou, un nettoyage DISM en échec, **ou** `-SelfTest` en échec |
| `2` | Erreur fatale non gérée (capturée par un filet de sécurité global qui affiche le message d'erreur avant de sortir) |

Un run normal peut se terminer en `1` quand un fichier de `%TEMP%` est tenu ouvert par une application en cours d'exécution.

Vérification après un run :

```powershell
echo $LASTEXITCODE
```

---

## Rapports générés

À chaque run (y compris `-DryRun`, et partiellement `-SelfTest`), le script écrit dans :

```
%USERPROFILE%\Desktop\Maintenance_Reports\Windows-Preflight-Cleaner\
```

| Fichier | Contenu |
|---|---|
| `Windows-Preflight-Cleaner-AAAA-MM-JJ_HH-mm-ss.html` | Rapport visuel : tuiles de synthèse, barre d'usage disque, tendance sur les 10 derniers runs, détail par cible avec statut coloré, journal des actions |
| `Windows-Preflight-Cleaner-AAAA-MM-JJ_HH-mm-ss.json` | Export complet de toutes les données du run |
| `Transcript-AAAA-MM-JJ_HH-mm-ss.log` | Transcript PowerShell brut |
| `Windows-Preflight-Cleaner-History.csv` | Historique cumulatif (append), jamais purgé |
| `Windows-Preflight-Cleaner-Baseline.json` | État du dernier run réel, pour calculer le delta au run suivant, jamais purgé, jamais écrasé par `-DryRun` |
| `Windows-Preflight-Cleaner-crash.log` | Écrit uniquement après une erreur fatale non gérée (code de sortie `2`) |

Les rapports HTML/JSON/Transcript plus anciens que `-RetainReportsDays` (60 jours par défaut) sont purgés automatiquement en fin de run (la baseline et l'historique ne sont jamais candidats).

Le chiffre principal du rapport est libellé **Free space change** : c'est une variation d'espace libre signée (elle peut être négative et inclut tout ce qui a écrit sur le disque entre-temps), alors que **Recovered** est la somme des gains par cible.

Dans le rapport HTML, chaque cible affiche un badge de statut :

| Badge | Signification |
|---|---|
| ✅ vert | Nettoyé |
| 🟡 `~` | Partiellement nettoyé (verrouillé/protégé en partie) |
| 🔴 `!` | Verrouillé ou protégé (rien n'a pu être supprimé) |
| ⬜ `-` | Déjà vide |
| 🟡 `≈` | Simulation (`-DryRun` uniquement) |

---

## Déploiement multi-machines

Le script est autonome (aucune dépendance externe autre que `robocopy.exe` et `DISM.exe`, intégrés à Windows).

1. **Distribuer** le fichier `.ps1` (copie réseau, GPO, outil de déploiement, ou clone de ce dépôt) vers un dossier local sur chaque machine.

2. **Approuver le certificat de signature** si une politique d'exécution stricte est en place (`-ExecutionPolicy AllSigned`/`RemoteSigned`) — magasin "Autorités de certification racines de confiance" ou "Personnes de confiance" selon la politique retenue. Sans quoi PowerShell refusera l'exécution.

3. **Exécuter `-SelfTest` en premier** sur chaque machine pour valider les prérequis avant tout nettoyage réel. Le code de sortie permet d'automatiser cette vérification.

4. **Planifier via le Planificateur de tâches Windows** (ou l'équivalent en environnement d'entreprise), avec `-Silent` obligatoire pour éviter tout blocage sur une invite interactive :

   | Champ | Valeur |
   |---|---|
   | Programme/script | `pwsh.exe` (ou `powershell.exe`) |
   | Arguments | `-NoProfile -ExecutionPolicy Bypass -File "C:\Scripts\Maintenance\Windows-Preflight-Cleaner.ps1" -Silent` |
   | Exécuter avec les autorisations maximales | Oui (nécessaire pour les droits administrateur) |

   **Groupes opt-in :** les cibles pouvant contenir des données utilisateur sont en opt-in. `-IncludeAll` les active toutes, y compris les téléchargements hors-ligne et les jump lists épinglées : évitez-le dans une tâche planifiée sauf intention explicite. Les caches des navigateurs et applications sont ignorés tant que l'application a une fenêtre visible : planifiez la tâche à un moment où la machine est inactive.

5. **Superviser via `$LASTEXITCODE`** plutôt que le parsing du transcript : un code `1` ou `2` justifie une vérification manuelle ou une alerte dans l'outil de supervision (un code `1` peut aussi apparaître sur un run normal quand un fichier de `%TEMP%` est tenu ouvert par une application en cours d'exécution).

6. Le CSV d'historique et la baseline JSON sont **propres à chaque machine** (stockés localement dans le profil de l'utilisateur qui exécute le script) : aucune donnée n'est centralisée automatiquement. Une remontée centralisée (partage réseau, collecte des JSON) reste à mettre en place séparément si nécessaire.

---

## Dépannage

<details>
<summary><strong>Une cible apparaît en rouge (!) ou jaune (~) dans le rapport</strong></summary>

Des fichiers étaient ouverts par une application au moment du nettoyage (ex : navigateur en cours d'exécution pendant le nettoyage de son cache). Fermer l'application concernée et relancer le script pour finir le nettoyage de cette cible. Le résumé de fin de run liste les cibles concernées avec le volume exact non récupéré.

<p align="center">
  <img src="https://raw.githubusercontent.com/NephVx2/Windows-Preflight-Cleaner/main/screenshots/09_html-report-detail-table-locked.png" width="80%">
</p>

Le tableau de détail (ci-dessus) et le journal des actions signalent tous deux les cibles partielles (`~`) et verrouillées (`!`) avec une bordure de gauche colorée et un décompte explicite, ex. `VS Code Logs : partial cleanup (41 removed, 29 locked)`.
</details>

<details>
<summary><strong><code>-OnlyTargets</code> ou <code>-SkipTargets</code> semble ne rien faire</strong></summary>

Vérifier l'orthographe exacte du nom de cible (voir [Ce que le script nettoie](#ce-que-le-script-nettoie), ou les noms affichés dans la console lors d'un run normal). Le script affiche un avertissement explicite en fin de run si un nom fourni ne correspond à aucune cible réelle. Ces paramètres gouvernent aussi `DNS Cache`, `Recycle Bin`, `DISM StartComponentCleanup` et `Restore Point`, et une liste séparée par des virgules dans une seule valeur est acceptée.
</details>

<details>
<summary><strong><code>-SelfTest</code> indique un FAIL</strong></summary>

Lire le libellé du test en échec : il correspond généralement à un prérequis système manquant (droits admin, service Windows arrêté, robocopy/DISM absent d'un environnement restreint, dossier rapports non inscriptible). Corriger le prérequis puis relancer `-SelfTest`.
</details>

<details>
<summary><strong>Le point de restauration échoue systématiquement</strong></summary>

Comportement normal de Windows si un point a déjà été créé dans les dernières 24h pour le type `MODIFY_SETTINGS` (throttle Windows, pas un bug du script). Le script vérifie qu'un nouveau point existe ensuite et signale `not created` sinon.
</details>

<details>
<summary><strong>Le gain disque mesuré est proche de 0 alors que des éléments ont été supprimés</strong></summary>

Normal : Windows peut réoccuper l'espace libéré quasi instantanément (cache disque, fichiers système temporaires générés en parallèle). Se référer plutôt à la colonne "Gain" par cible dans le rapport HTML, qui mesure précisément l'espace libéré pour chaque dossier nettoyé. Le chiffre principal est libellé **Free space change** : c'est une variation d'espace libre signée, qui peut être négative.
</details>

<details>
<summary><strong>Des lignes semblent décalées après redimensionnement de la fenêtre console</strong></summary>

Redimensionner la console en cours de run (ou après la fin, avant de la fermer) peut décaler visuellement des lignes déjà affichées. C'est une limitation inhérente au reflow de `conhost`/Windows Terminal, pas un bug du script : chaque ligne console est composée de plusieurs segments `Write-Host` colorés séparés, et le host console ne les redessine pas toujours correctement face à une nouvelle largeur. Purement cosmétique — les données réelles (HTML/JSON/CSV/transcript) ne sont affectées dans aucun cas. Évite de redimensionner la fenêtre pendant que le script tourne, ou utilise "Exécuter en tant qu'administrateur" plutôt qu'un simple double-clic, qui s'affiche via le Windows Terminal, plus tolérant au redimensionnement (voir [Raccourci bureau](#raccourci-bureau)).
</details>

<details>
<summary><strong>Une cible affiche <code>» skipped (...)</code></strong></summary>

Le message donne la raison :

- `opt-in: -Include...` — la cible appartient à un groupe en opt-in ; activez-le avec le switch indiqué, `-IncludeAll`, ou en la nommant dans `-OnlyTargets` (voir [Cibles en opt-in](#cibles-en-opt-in)).
- `<app> is open - close it or use -ForceRunningApps` — l'application a une fenêtre visible. Fermez-la et relancez, ou passez `-ForceRunningApps`.
- `Windows servicing in progress: TiWorker.exe is running` — Windows installe ou nettoie des composants. Relancez quelques minutes plus tard (DISM démarre lui-même `TiWorker.exe`, donc deux runs consécutifs peuvent déclencher ce message).
- `-SkipTargets` / `outside -OnlyTargets` — vos propres filtres.
</details>

<details>
<summary><strong>Une cible affiche <code>! SAFETY ... target refused</code></strong></summary>

La cible contient une junction ou un lien symbolique de répertoire (ou un dossier impossible à inspecter), ou son chemin n'est pas sur la liste blanche. Le script la refuse volontairement : `robocopy /MIR` purgerait à travers le lien et supprimerait des fichiers de sa destination. Le message nomme le lien trouvé. Supprimez le lien, ou laissez la cible de côté. Un refus termine le run avec le code de sortie `1`.
</details>

<details>
<summary><strong>Le script se termine avec le code 1 alors que le run semblait normal</strong></summary>

Généralement un fichier de `%TEMP%` tenu ouvert par une application en cours d'exécution (la ligne `User Temp` affiche `~ ... locked/protected`). Fermez l'application et relancez, ou ignorez-le : le résumé de fin de run liste ce qui n'a pas pu être récupéré.
</details>

---

<sub>Windows-Preflight-Cleaner v5.4.0 — construit et durci via des tests itératifs en conditions réelles.</sub>
