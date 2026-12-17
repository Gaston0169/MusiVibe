# Media Stream Inspector / Parser (Module pédagogique)

Ce module (`MusiVibe/Core/MediaInspector/`) illustre une architecture propre en couches pour inspecter un **manifeste multimédia JSON générique** (fixtures locales ou flux de démonstration autorisés) avec **Swift 6 strict concurrency** (`complete`), sans aucun appel réseau en dur et sans `force-unwrap` (`!`).

## Architecture en 3 couches

1. **Modèles typés & erreurs (`StreamInspectionModels.swift`)**
   - `MediaFormatDescriptor` : représentation immuable d'un format (identifiant, conteneur, codec audio/vidéo, débit en bps/kbps, fréquence d'échantillonnage, URL validée).
   - `StreamMetadata` : métadonnées validées d'un flux (`id`, `title`, `durationSeconds`, `formats`).
   - `StreamFormatFilter` : critères de filtrage et de classement (`audioOnly`, `preferredAudioCodecs`, `maxBitrateBps`).
   - `StreamInspectionError` : erreurs typées `Sendable` couvrant URL invalide, schéma non supporté, timeout, accès refusé, réseau indisponible, réponse malformée et absence de format valide.

2. **Analyseur & sélecteur pur (`MediaStreamParser.swift`)**
   - Décode un schéma JSON générique :
     ```json
     {
       "id": "demo-001",
       "title": "Sample Track",
       "durationSeconds": 215.5,
       "formats": [
         {
           "id": "audio-aac-128",
           "container": "m4a",
           "audioCodec": "aac",
           "videoCodec": null,
           "bitrateBps": 128000,
           "sampleRateHz": 44100,
           "url": "https://cdn.example.org/demo-001/audio-128.m4a"
         }
       ]
     }
     ```
   - Valide chaque format individuellement (URL HTTPS publique via `URLValidator(.directAudioPublicHTTPS)`, au moins un codec audio ou vidéo, débit strictement positif, déduplication par `id`).
   - Classe de façon déterministe (`selectFormats` / `bestFormat`) : priorité au codec audio préféré, puis débit décroissant, puis `id` croissant.

3. **Orchestrateur, source injectable & journalisation (`MediaStreamInspector.swift`)**
   - `StreamManifestProviding` : protocole injectable permettant d'utiliser `InMemoryStreamManifestProvider` (fixtures de test/démo) ou un client HTTP autorisé.
   - Validation stricte de l'URL d'entrée avant tout appel au provider (rejet de `http://`, `file://`, identifiants `user:pass`, ports non-443 et adresses privées/SSRF).
   - Journalisation structurée via `OSLog.Logger` sans exposer de données sensibles.

## Note de conformité (CGU YouTube & API officielles)

Ce module est **strictement pédagogique** et ne contient aucun code de scraping, de décodage propriétaire ou d'extraction de flux YouTube.

- **Limites légales et contractuelles :** les Conditions d'Utilisation de YouTube et les règles de l'App Store interdisent d'extraire, de télécharger ou de contourner le lecteur officiel pour récupérer les flux audio/vidéo bruts en dehors des canaux fournis par YouTube.
- **Limites techniques :** les formats et mécanismes de protection des plateformes propriétaires changent fréquemment, rendant tout extracteur non officiel instable.
- **Bonne pratique en production :** s'appuyer exclusivement sur des **API/SDK officiels** (YouTube Data API v3 + IFrame Player, Apple `MusicKit`, etc.) ou sur des **médias autorisés / fichiers appartenant à l'utilisateur** (import local ou serveur personnel).
