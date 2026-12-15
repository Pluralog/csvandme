# App Store metadata — CSVandMe

Texts to paste into App Store Connect (App → App Store tab → per language). Limits: name and
subtitle 30 characters, promotional text 170, keywords 100 bytes (comma-separated, no spaces after
commas, words from name and subtitle are indexed anyway), description 4000. The subtitle is the
brand tagline and stays English in every language (see CLAUDE.md, “Name and branding”).
Trademarked names of other products (Excel, Numbers, OpenRefine) are left out of keywords
(guideline 2.3.7); in the description they only describe file compatibility.

## Shared answers

| Field | Value |
|---|---|
| Name | CSVandMe |
| Subtitle | Advanced CSV Editor & Viewer |
| Primary category | Productivity |
| Secondary category | Developer Tools |
| Age rating | all questions “None” / “No” → 4+ |
| App Privacy | “Data Not Collected” |
| Privacy policy URL | `https://github.com/Pluralog/csvandme/blob/main/docs/PRIVACY.md` |
| Support URL | `https://github.com/Pluralog/csvandme/issues` |
| Copyright | © 2026 Pluralog |
| Export compliance | answered by `ITSAppUsesNonExemptEncryption = false` in Info.plist |
| Content rights | no third-party content |

**App Review notes** (English only):

> CSVandMe is a document-based table viewer/editor. No account or sign-in is needed and the app
> makes no network connections. To try it quickly: on launch the Welcome window offers
> “Open Sample Table”. Large-file performance can be tested with any CSV file. The “AI
> Instruction” command (Data menu, ⌥⌘K) uses Apple Intelligence on device and is only available on
> Macs where Apple Intelligence is enabled; all other features work without it.

**Screenshots:** 16:10, one of 1280×800, 1440×900, 2560×1600 or 2880×1800 px, 1–10 per language
(the German set can be reused for other languages if no localized ones exist). Suggested set:
1. a large CSV (millions of rows) with the status bar showing the row count and selection sum,
2. **local AI:** the AI instruction sheet rating the sentiment of a feedback column per cell,
3. **anonymize for AI:** Data → Replace with IDs on name and email columns,
4. AutoFilter popover with the condition menu open,
5. column profile with chart and issues,
6. GREL editor with preview,
7. Find Duplicates,
8. SQL console.

---

## English (U.S.)

**Promotional text**
Open CSV files with millions of rows in seconds. Filter, clean, compare and convert tables — entirely on your Mac, without sending a single value anywhere.

**Keywords**
spreadsheet,table,anonymize,pseudonymize,ai,data cleaning,large files,tsv,xlsx,json,duplicates,sql

**Description**
CSVandMe is a native Mac app for tables — built for very large CSV files. Ten million rows open in a few seconds, sorting and full-text search take moments, and your files never leave your Mac.

OPEN ANYTHING TABULAR
• CSV, TSV and text with any separator or fixed width, XLSX, ODS, XML, JSON and JSON Lines — also compressed (.gz, .zip)
• Character set, separator, quoting, header row and number format are detected automatically
• A structure check reports rows with a different number of fields, unclosed quotes and mixed line endings

VIEW AND FIND
• Sort by several columns, AutoFilter like in a spreadsheet, a quick filter in the toolbar
• Find & replace with regular expressions
• Freeze columns, split the window, bookmarks, a row as a form, go to row or column

CLEAN AND TRANSFORM
• Column profile with charts and issues: invalid emails, postal codes without leading zeros, stray spaces, different spellings
• Duplicates: exact, fuzzy, or by sound
• Expressions in the GREL language known from OpenRefine — 77 functions with live preview
• Split and merge columns, fill series, repair garbled characters (“KÃ¶ln” → “Köln”)

LOCAL AI AND ANONYMIZATION
• Anonymize names, emails, addresses or phone numbers before you hand a table to a cloud AI service or a colleague — processed entirely on your Mac
• Describe a change in your own words (“anonymize the names”, “translate into English”, “extract the year”) — Apple Intelligence runs on device, and a preview shows the result before anything changes
• Replace personal data with random IDs and restore them later from a key file — share pseudonymized data, merge the results back

WORK WITH SEVERAL TABLES
• Look up values in another table, append files, group and aggregate, compare two files
• SQL over the open tables
• Validate against a Frictionless Table Schema

REPEAT AND AUTOMATE
• Every change is listed in the history; save the steps as a recipe and apply it to next month’s file or a whole folder
• Shortcuts actions and a Services menu entry

SAVE THE WAY YOU NEED
• CSV in the original dialect — unchanged rows are written byte for byte
• “CSV for Excel”, TSV, XLSX and ODS; export as JSON, Markdown, HTML, SQL or fixed width

PRIVATE BY DESIGN
No account, no analytics, no tracking. The app contains no network code and runs in the App Sandbox.

Available in English, German, French and Spanish. Open source under the Apache License 2.0.

**What’s New (1.0)**
First release.

---

## German

**Werbetext**
Öffne CSV-Dateien mit Millionen Zeilen in Sekunden. Filtern, bereinigen, vergleichen und umwandeln — komplett auf deinem Mac, ohne dass ein einziger Wert ihn verlässt.

**Schlüsselwörter**
tabelle,anonymisieren,pseudonymisieren,ki,daten bereinigen,große dateien,xlsx,json,tsv,dubletten

**Beschreibung**
CSVandMe ist eine native Mac-App für Tabellen — gebaut für sehr große CSV-Dateien. Zehn Millionen Zeilen öffnen sich in wenigen Sekunden, Sortieren und Volltextsuche dauern nur Augenblicke, und deine Dateien verlassen den Mac nie.

ALLES TABELLARISCHE ÖFFNEN
• CSV, TSV und Text mit beliebigem Trennzeichen oder fester Breite, XLSX, ODS, XML, JSON und JSON Lines — auch komprimiert (.gz, .zip)
• Zeichensatz, Trennzeichen, Anführungszeichen, Kopfzeile und Zahlenformat werden automatisch erkannt
• Eine Strukturprüfung meldet Zeilen mit abweichender Feldzahl, offene Anführungszeichen und gemischte Zeilenenden

ANSEHEN UND FINDEN
• Nach mehreren Spalten sortieren, AutoFilter wie in einer Tabellenkalkulation, Schnellfilter in der Symbolleiste
• Suchen & Ersetzen mit regulären Ausdrücken
• Spalten fixieren, Fenster teilen, Lesezeichen, Zeile als Formular, gehe zu Zeile oder Spalte

BEREINIGEN UND UMWANDELN
• Spaltenprofil mit Diagrammen und Auffälligkeiten: ungültige E-Mails, Postleitzahlen ohne führende Null, überzählige Leerzeichen, abweichende Schreibweisen
• Dubletten: exakt, unscharf oder nach Klang (Kölner Phonetik)
• Ausdrücke in der aus OpenRefine bekannten Sprache GREL — 77 Funktionen mit Live-Vorschau
• Spalten teilen und zusammenführen, Reihen ausfüllen, kaputte Umlaute reparieren („KÃ¶ln“ → „Köln“)

LOKALE KI UND ANONYMISIERUNG
• Namen, E-Mails, Adressen oder Telefonnummern anonymisieren, bevor du eine Tabelle an einen KI-Dienst in der Cloud oder an Kolleg:innen weitergibst — komplett auf deinem Mac
• Änderungen in eigenen Worten beschreiben („anonymisiere die Namen“, „übersetze ins Englische“, „ziehe das Jahr heraus“) — Apple Intelligence arbeitet auf dem Gerät, eine Vorschau zeigt das Ergebnis, bevor sich etwas ändert
• Personenbezogene Daten durch Zufalls-IDs ersetzen und später über eine Schlüsseldatei wiederherstellen — pseudonymisierte Daten weitergeben, Ergebnisse wieder zusammenführen

MIT MEHREREN TABELLEN ARBEITEN
• Werte in einer anderen Tabelle nachschlagen, Dateien anhängen, gruppieren und zusammenfassen, zwei Dateien vergleichen
• SQL über die geöffneten Tabellen
• Prüfung gegen ein Frictionless Table Schema

WIEDERHOLEN UND AUTOMATISIEREN
• Jede Änderung steht im Verlauf; speichere die Schritte als Rezept und wende es auf die Datei des nächsten Monats oder einen ganzen Ordner an
• Kurzbefehle-Aktionen und ein Eintrag im Dienste-Menü

SPEICHERN, WIE DU ES BRAUCHST
• CSV im Originalformat — unveränderte Zeilen werden Byte für Byte geschrieben
• „CSV für Excel“, TSV, XLSX und ODS; Export als JSON, Markdown, HTML, SQL oder feste Breite

DATENSCHUTZ EINGEBAUT
Kein Konto, keine Statistik, kein Tracking. Die App enthält keinen Netzwerkcode und läuft in der App-Sandbox.

Auf Deutsch, Englisch, Französisch und Spanisch. Open Source unter der Apache License 2.0.

**Neue Funktionen (1.0)**
Erste Version.

---

## French

**Texte promotionnel**
Ouvrez en quelques secondes des CSV de plusieurs millions de lignes. Filtrez, nettoyez, comparez, convertissez — sur votre Mac, sans envoyer la moindre valeur.

**Mots-clés**
tableur,anonymiser,pseudonymiser,ia,données,nettoyage,gros fichiers,xlsx,json,tsv,doublons,sql

**Description**
CSVandMe est une app Mac native pour les tableaux, conçue pour les très gros fichiers CSV. Dix millions de lignes s’ouvrent en quelques secondes, le tri et la recherche ne prennent qu’un instant, et vos fichiers ne quittent jamais votre Mac.

OUVRIR TOUT CE QUI EST TABULAIRE
• CSV, TSV et texte avec n’importe quel séparateur ou à largeur fixe, XLSX, ODS, XML, JSON et JSON Lines — également compressés (.gz, .zip)
• Jeu de caractères, séparateur, guillemets, ligne d’en-tête et format des nombres détectés automatiquement
• Un contrôle de structure signale les lignes au nombre de champs différent, les guillemets non fermés et les fins de ligne mélangées

AFFICHER ET TROUVER
• Tri sur plusieurs colonnes, filtre automatique comme dans un tableur, filtre rapide dans la barre d’outils
• Rechercher et remplacer avec des expressions régulières
• Figer des colonnes, scinder la fenêtre, signets, une ligne sous forme de formulaire, aller à une ligne ou une colonne

NETTOYER ET TRANSFORMER
• Profil de colonne avec graphiques et anomalies : e-mails invalides, codes postaux sans zéro initial, espaces superflues, graphies différentes
• Doublons : exacts, approchants ou phonétiques
• Expressions dans le langage GREL connu d’OpenRefine — 77 fonctions avec aperçu en direct
• Scinder et fusionner des colonnes, remplir des séries, réparer les caractères corrompus (« KÃ¶ln » → « Köln »)

IA LOCALE ET ANONYMISATION
• Anonymisez noms, e-mails, adresses ou numéros de téléphone avant de confier un tableau à un service d’IA dans le cloud ou à un collègue — entièrement sur votre Mac
• Décrivez une modification en vos propres mots (« anonymise les noms », « traduis en anglais », « extrais l’année ») — Apple Intelligence travaille sur l’appareil, et un aperçu montre le résultat avant toute modification
• Remplacez les données personnelles par des identifiants aléatoires et restaurez-les plus tard grâce à un fichier de clés — partagez des données pseudonymisées, réintégrez les résultats

TRAVAILLER AVEC PLUSIEURS TABLEAUX
• Rechercher des valeurs dans un autre tableau, ajouter des fichiers, regrouper et agréger, comparer deux fichiers
• SQL sur les tableaux ouverts
• Validation selon un Frictionless Table Schema

RÉPÉTER ET AUTOMATISER
• Chaque modification figure dans l’historique ; enregistrez les étapes comme recette et appliquez-la au fichier du mois suivant ou à un dossier entier
• Actions Raccourcis et une entrée dans le menu Services

ENREGISTRER COMME VOUS EN AVEZ BESOIN
• CSV dans le dialecte d’origine — les lignes inchangées sont écrites octet par octet
• « CSV pour Excel », TSV, XLSX et ODS ; export en JSON, Markdown, HTML, SQL ou largeur fixe

LA CONFIDENTIALITÉ PAR CONCEPTION
Aucun compte, aucune statistique, aucun pistage. L’app ne contient aucun code réseau et s’exécute dans la sandbox d’Apple.

Disponible en français, anglais, allemand et espagnol. Open source sous licence Apache 2.0.

**Nouveautés (1.0)**
Première version.

---

## Spanish (Spain)

**Texto promocional**
Abre en segundos archivos CSV con millones de filas. Filtra, limpia, compara y convierte tablas, todo en tu Mac y sin enviar ni un solo valor a ninguna parte.

**Palabras clave**
hoja de cálculo,anonimizar,seudonimizar,ia,datos,limpieza,archivos grandes,xlsx,json,duplicados

**Descripción**
CSVandMe es una app nativa para Mac pensada para tablas y, sobre todo, para archivos CSV muy grandes. Diez millones de filas se abren en pocos segundos, ordenar y buscar lleva un instante y tus archivos nunca salen de tu Mac.

ABRE CUALQUIER TABLA
• CSV, TSV y texto con cualquier separador o de ancho fijo, XLSX, ODS, XML, JSON y JSON Lines, también comprimidos (.gz, .zip)
• Juego de caracteres, separador, comillas, fila de encabezado y formato numérico se detectan automáticamente
• Una comprobación de estructura señala filas con un número distinto de campos, comillas sin cerrar y finales de línea mezclados

VER Y ENCONTRAR
• Ordena por varias columnas, autofiltro como en una hoja de cálculo, filtro rápido en la barra de herramientas
• Buscar y reemplazar con expresiones regulares
• Inmoviliza columnas, divide la ventana, marcadores, una fila como formulario, ir a una fila o columna

LIMPIAR Y TRANSFORMAR
• Perfil de columna con gráficos e incidencias: correos no válidos, códigos postales sin cero inicial, espacios sobrantes, grafías distintas
• Duplicados: exactos, aproximados o por sonido
• Expresiones en el lenguaje GREL conocido de OpenRefine: 77 funciones con vista previa en vivo
• Divide y combina columnas, rellena series, repara caracteres dañados («KÃ¶ln» → «Köln»)

IA LOCAL Y ANONIMIZACIÓN
• Anonimiza nombres, correos, direcciones o teléfonos antes de pasar una tabla a un servicio de IA en la nube o a un compañero, todo en tu Mac
• Describe un cambio con tus propias palabras («anonimiza los nombres», «traduce al inglés», «extrae el año»): Apple Intelligence trabaja en el dispositivo y una vista previa muestra el resultado antes de cambiar nada
• Sustituye datos personales por ID aleatorios y recupéralos después con un archivo de claves: comparte datos seudonimizados y vuelve a unir los resultados

TRABAJAR CON VARIAS TABLAS
• Busca valores en otra tabla, añade archivos, agrupa y resume, compara dos archivos
• SQL sobre las tablas abiertas
• Validación con un Frictionless Table Schema

REPETIR Y AUTOMATIZAR
• Cada cambio aparece en el historial; guarda los pasos como receta y aplícala al archivo del mes que viene o a una carpeta entera
• Acciones de Atajos y una entrada en el menú Servicios

GUARDA COMO LO NECESITES
• CSV en el dialecto original: las filas sin cambios se escriben byte a byte
• «CSV para Excel», TSV, XLSX y ODS; exporta como JSON, Markdown, HTML, SQL o ancho fijo

PRIVACIDAD DE SERIE
Sin cuenta, sin estadísticas, sin rastreo. La app no contiene código de red y se ejecuta en el sandbox de Apple.

Disponible en español, inglés, alemán y francés. Código abierto con licencia Apache 2.0.

**Novedades (1.0)**
Primera versión.
