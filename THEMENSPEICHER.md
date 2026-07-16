# Bugs and improvements

# Features

## Abteilungen
In the same way as Fäche, Räume and so on we need Abteilungen. They have a name and a primary Color. Teachers and classes can be designated to exactly zero or one abteilungen. We use that for filtering views and default ordering The class and teacher view. Reordering in the class and teacher view is only possible within the same Abteilung. Make a visible gap somehow between abteilungen in the wall. Create spanned headline over the columns with the abteilungs headline. Teachers or classes not having an own color (check if dialogs allow to reset color to null) will inherit the Abteilungs-Color.

Your working steps:
1. create a detail analysis of the feature and check what meaningful aspects I have missed. I may have missed out some aspects that follow from the idea itself, for example all kinds of filters should then take care of Abteilungen too. That includes dialogs where classes or teachers are selected: should be able to select all by abteilung. And changes in the wall, for example creating a super-headline which then contains all classes by Abteilung and reorderin can only take place within the Abteilung. But of course Abteilungen itself can be reordered. This is at least Helpful for class and teacher mode of the wall. What else may I have missed?
2. plan the implementation
3. implement it
4. implement and execute tests
