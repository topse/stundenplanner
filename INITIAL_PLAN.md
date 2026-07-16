# Übersicht

Dies wird ein Tool zur Stundenplanung für eine Schule. Zur Zeit gibt es hierfür einen "analogen" Prozess. Es gibt eine Steckwand. Diese ist von oben nach unten eingeteilt in 5 Tage (Montag bis Freitag) und jeder Tag ist ausserdem von oben nach unten eingeteilt in 8 Steckplätze für die 8 Stunden, die zu vergeben sind. Von links nach rechts werden oben in der ersten Zeile Kärtchen mit den Klassen gesteckt.

Die Planung sieht nun so aus, dass es für jede Lehrkraft Namensplättchen gibt, die in die Stundensteckplätze gesteckt werden, so lange, bis sich ein guter Stundenplan ergeben hat.

Dieses Verfahren hat sich bewährt und sollte optisch hier in eine digitale Abbildung umgesetzt werden, damit man flexibler planen kann und nicht immer von "der Wand" abhängig ist.

# Datenspeicherung

Die Daten werden mit dart_mappable serialisiert und über die Bibliothek dart_couch (OfflineServerFirst) in einer CouchDb gespeichert, so dass gleichzeitige Arbeit mehrere Kollegen am Plan möglich wird über den CouchDb eigenen Synchronisationsmechanismus. Um gute Zusammenarbeit zu gewährleisten, müssen die Dokumente möglichst klein sein, sonst gibt es bei der Arbeit mehrere Kollegen am selben Plan ständig Kollisionen beim Speichern von Daten.

## Beispiel:

Es gibt einen Datentyp "Klasse", diese hat eine UUID und einen Namen. Die Stunden, die in der Klasse gespeichert sind, bekommen eigenen kleine Dokumente, diese enthalten z.B. ebenfalls eine UUID (nötig?) und dann noch eine Zahl von 1-5 die dem Tag entspricht und eine Zahl von 1-8 die der Stunde entspricht. Weiterhin gibt es ein Datenfeld "Stunde", in dem die UUID der zugehörigen Stunde zugeordnet wird. Außerdem gibt es den Lehrer, der ebenfalls über eine UUID verknüpft wird.

Um auf die Klasse mit den Ihr zugeordneten Stunden performant zugreifen zu können, müssen geschickt Views in CouchDb genutzt werden, die z.B. so abgefragt werden können, dass das erste Dokument die Klasse und die weiteren Dokumente die zugehörigen Stunden in richtig geordneter Reihenfolge sind.

## Projektstruktur

Das Projekt hat auch ein paar globale Eigenschaften, die das Projekt definieren, z.B. einen String mit der Schuljahresbezeichnung, außerdem die Definition, ob der Samstag als Wochentag mit verplant werden soll (default false) und wie viele Stundenslots pro Tag es gibt. Hierbei ist 8 der Default Value, dieser kann aber zwischen 6 und 10 eingestellt werden.

### Lehrer

Im Projekt muss es möglich sein, die zu verplanenden Kolleginnen und Kollegen anzulegen, die später als "Stundenplättchen" im Plan verteilt werden sollen. Jeder Kollege bekommt einen Namen, einen Kurznamen zur Anzeige im Plan, eine Farbe, die später zur Darstellung der Plättchen genutzt wird und Stundenanzahl, für die er verplant werden darf. Bei der Stundenanzahl handelt es sich um einen Wert, der auch halbe Stunden, z.B. 24.5 enthalten kann. Außerdem wird eine UUID benötigt.

### Klassen

Klassen wurden oben schon im Beispiel genannt. Zusätzlich brauchen Sie eine Farbe, die bei der Darstellung der "Wand" als Hintergrundfarbe für die jeweilige Spalte verwendet wird.

# UI

## Login und dart_couch

Zum Login können die "Standard-Klassen" aus dart_couch verwendet werden. Es gibt dort eine Library dart_couch_widgets (die übrigend die transitive Abhängigkeit zu dart_couch mitbringt):

dependencies:
  dart_couch_widgets:
    git:
      url: https://github.com/topse/dart_couch
      path: packages/dart_couch_widgets

In dart_couch_widgets ist ein login helper Dialog definiert, ein ReplicationStateProxyDialog und auch ein Widget für die AppBar die den aktuellen Status der Serververbindung zeigt (siehe example in dart_couch.)

## Simulation der "Wand"

Die Wand wird wie für das Projekt konfiguriert mit oder ohne Samstag und pro Tag mit der definierten Anzahl Stunden gezeigt. Es gibt immer einen "+" Button rechts von der letzten dargestellten Klasse, mit dessen Hilfe eine neue Klasse angelegt werden kann. Klassen können jederzeit verschoben werden, damit ist vertauschen der Reigenfolge gemeint (per Drag and Drop). Außerdem können Klassen natürlich gelöscht werden.

Die Wand muss grafisch richtig gut aussehen, gut bedienbar sein und "Spaß" machen. Das heißt: Durch den mittleren Mausbutton muss ich die Wand ganz einfach überall hin bewegen können und durch STRG+Mausrad muss ich perfekt zoomen können.

### Einfügen der Lehrer in Stundenslots

Es gibt diese Möglichkeiten:

1. Einen leeren Stundenslot anklicken, woraufhin sich ein Dropdown zeigt, in dem man durch tippen die angezeigten Lehrkräfte filter und den gewünschten aussuchen kann. Kollegen, die in diesem Zeitslot einen Konflikt hervorrufen, weil sie schon in einer anderen Klasse verplant sind, werden in der Liste Rot angezeigt, das Verplanen ist trotzdem erlaubt. Konflikte werden außerdem (siehe 2.) auf der Wand angezeigt.
2. Wenn ein Stundenslot bereits ein Lehrerplättchen hat, kann man dieses durch drag and drop woanders hin verschieben. Bei diesem Verschiebeprozess wird farblich markiert, bei welchen Feldern es einen Konflikt gibt, weil der Lehrer auf diesem Zeitslot bereits in einer anderen Klasse verplant ist. Es wird allerdings die Verplanung nicht verhindert. Lediglich während des Drag and Drops die Farbmarkierung der "verbotenen" Zeitslots und wenn ein Konflikt vorliegt, dann bekommen die Lehrerplättchen eine Rote Outline mit einem Glow-Effekt, um den Konflikt gut sichtbar zu machen.
3. wie 2, aber wenn man beim anklicken des zu verschiebenen Plättchens die ALT-Taste festhält, wird eine Kopie erstellt.
4. Auf Wunsch kann auf der rechten Seite ein Bereich eingeblendet werden, die eine grafische Repräsentation von "Stapeln der Lehrkräfteplättchen" zeigt, so dass man diese per Drag and Drop auf den Plan ziehen kann.

### Spezialfälle bei der Stundenplanung

#### Mehrere Kollegen in selben Zeitslot einer Klasse

Fachpraxiskollegen haben oftmals gleichzeitig Unterricht mit einer Theorielehrkraft oder ein Referendar ist zusammen mit einem ausgebildeten Lehrer. Dies muss abgebildet werden, indem in einem Zeitslot gleichzeitig zwei Lehrerplättchen nebeneinander auftauchen können. Von der UI her stelle ich mir das so vor

1. Drap and Drop. Wenn ein Lehrerplättchen per Drag and Drop auf ein bereits bestehendes Lehrerplättchen gedropt werden soll, werden auf dem entsprechenden Dropziel zwei Dropzones dargestellt: linker Bereich für "Ersetzen", rechter Bereich für "hinzufügen". Wenn ich es recht überlege brauchen wir einen dritten Bereich "tauschen", falls das zu droppende Plättchen irgendwo anders aus dem Stundenplan kommt
2. Wenn ich mit der Maus über ein Plättchen hovere, dann sollte am rechten Rand ein kleines "plus" feld erscheinen. Dieses kann man zum hinzufügen einer weiteren Lehrkraft (dann wie oben beschrieben per Dropdown) verwenden. Jetzt wo ich das gerade überlegt: am linken Rand ist ein "Delete" feld, um das Lehrerplättchen an dieser Stelle aus dem Plan zu entfernen.

Wenn eine solche Kopplung erstmal vorliegt, werden die beiden Lehrerplättchen als Einheit betrachtet, solange die Kopplung nicht aufgehoben wird. Das bedeutet: Alle Aktionen wie z.B. verschieben, wird mit beiden Plättchen durchgeführt.

Die Kopplung wird aufgehoben, wenn man mit der Maus über das gemeinsame Plättchen hoverd. Dann erscheint auf der Grenze zwischen den beiden Plättchen ein Button zur Auflösung der Kopplung, woraufhin der zweite Kollege entfernt wird.

#### Mehrere Kollegen, die gleichzeitig in zwei Klassen unterrichten müssen

Es gibt weiterhin den Fall, dass es sein kann, dass zwei Klassen für eine Stunde in Kurse eingeteilt werden müssen. Nehmen wir das Beispiel Lehrer A in Klasse A und Lehrer B in Klasse B und dass soll im selben Zeitslot sein, weil die Klassen dort zwischen den Kollegen anders aufgeteilt werden müssen.

Hierfür brauchen wir eine Funktion, um die Kopplung festzulegen. Die Stunden müssenm, wenn gekoppelt, zusammengehalten werden, z.B. beim Verschieben. Wobei zu beachten ist, dass diese Stunden natürlich nur noch "hoch und runter", aber nicht mehr in andere Klassen verschoben werden dürfen.

Mein Vorschlag für die UI: Wenn man SHIFT festhält und die beiden Stunden auswählt, gibt es im Menu einen Kopplungsbutton. Wenn die Stunden gekoppelt sind, wird dies durch ein Kopplungssymbol in beiden Stundenplättchen dargestellt, wobei das Kopplungssymbol mit einer Zahl für den Kopplungsvorgang versehen wird.

Wenn man mit der Maus über eine so gekoppelts Stunde hovered, entsteht ein "de-koppeln" button und außerdem werden beide zusammengehörende Stunden durch eine Farbige Outline mit Glow Effekt markiert.

## Optimierung der Darstellung

Wenn im Plan mehrere Stunden der gleichen Art (also inklusive Kollegen, mehrere Kollegen und Kopplung) direkt untereinanderstecken, dürfen diese als ein Zusammengefasstes Plättchen dargestellt werden. Wenn man mit der Maus drüber hoverd, gelten die oben beschriebenen Bearbeitungsmethoden (verschieben, links und rechts buttons zum koppeln oder entfernen) für den gesamten Block, außer man hält die ALT-Taste fest -- dann wird in der Darstellung sofort aufgelöst in einzelne Darstellung der Stunden und man kann dann jede Stunde einzeln bearbeiten.