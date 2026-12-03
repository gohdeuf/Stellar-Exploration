# 🌌 Stellar Exploration - Roadmap

This roadmap outlines the core goals and milestones for the upcoming versions of Stellar Exploration.

---

## 🛠️ Next Milestone: Version 0.3.0

### 🧠 Advanced AI & Learning System (Core Feature)
* **Lernbasis:** Die Trainings-Flag `TRAINING_ENABLED` in `scripts/ai/AIController.gd` schaltet persistentes Lernen mit `1` ein und `0` aus. SQLite speichert beobachtete Spieleraktionen pro Fraktion; NPC-Sensoren begrenzen, welche Fraktion diese Aktionen erfasst.
* **Lua-Utility-Grundlage:** `scripts/ai/utility_ai.lua` berechnet adaptive Kampfprioritäten aus Waffen-, Schild- und Warp-Verhalten. Waffenwahl, Schildwechsel, Warp und Abbau liefern Beobachtungen.
* **Headless-Trainer:** `godot --headless --path . -- --train-ai` startet 40 Generationen Gewichtstraining für die drei feindlichen Fraktionen. `TRAINING_ENABLED` muss dafür auf `1` stehen; Ergebnisse landen fraktionsgetrennt in SQLite und werden im Spiel angewendet.
* **Gegner-Basis:** Pro betretenem System kann ein gespeicherter Raider mit geometrischem Platzhaltermodell erscheinen. Er nutzt PSE und Torpedos, entscheidet per Lua zwischen Angriff, Annäherung und Ausweichen und hat lokal gespeicherten Treibstoff/Munition. Sensorreichweite: standardmäßig 2000, pro Schiff einstellbar.
* **Vier Fraktionen:** Die friedliche Sol-Allianz kontrolliert Sektoren in weniger als 20 Sektoren Abstand zu Sol; drei feindliche Fraktionen besetzen die äußeren Ringe bis 40, bis 60 und ab 60 Sektoren. Schiffe und Kartensysteme zeigen ihre Fraktionsfarbe; die Sol-Allianz weicht nur aus, wenn sie angegriffen wird.
* **Galaxiekarte:** Speichert entdeckte Sektoren dauerhaft, zeigt auch leere Sektoren und passt beim Öffnen den Ausschnitt an. Gegnerpositionen sind schaltbar; Systeme und Planeten können gesucht und fokussiert werden.
* **Noch offen:** Strategische Flotten-/Wirtschafts-KI und physisch baubare Aufklärungsstationen.

### 🚀 Physics & Orbit Fixes
* **First-Person Orbit Lock:** ✅ The ship follows its orbit carrier's full transform, including rotation, during bridge view and across world rebases.
* **Orbit Mining Refinement:** ✅ Manual extraction is limited to a nearby planet the ship is currently orbit-locked to; switching targets persists the previous planet's resources.

### 🏭 Economy & Logistics Foundation
* **Physisch Rohstoff-Kette:** ✅ Implement local SQLite inventories for individual stations and freighters.
* **Isotope Hierarchy:** ✅ Add harvesting logic for Hydrogen (¹H), Deuterium (²H), and rare Tritium (³H) within stellar nebulae.
* **Refinery Stations:** ✅ Buildable refinery modules convert minerals and hydrogen into Durasteel using station power.

### Sound Engine
* **Ambient-Musik:** läuft weiterhin unabhängig von der Umgebung.
* **Schiffsantrieb:** spielt `assets/ship/music/player_engine.ogg` nur, wenn die aktive Kamera in einem Nebelvolumen oder an Bord ist.
* **Treffergeräusche:** Torpedo- und PSE-Treffer am Spielerschiff spielen `torpedo_impact.ogg` beziehungsweise `pse_impact.ogg` aus `assets/ship/music/`.
---

## 🛰️ Future Milestones (Version 0.4.0+)
* **Solar Antimatter Collection:** Stations orbiting close to stars utilizing high energy to harvest Antimatter.
* **In-Game Mod Catalog:** Safe Lua-only addon repository fetched dynamically via GitHub API.
* **Direct-IP Multiplayer:** Serverless cooperative gameplay via direct connection.
* **Land and Build on Planets:** You can enter any planet and explore it and build stations on that planet.
* **Implement all of these features at some point:** [This is a extra file because it contains allot of information on how to implement these thing and how](./plan-feature-implementation.md)
