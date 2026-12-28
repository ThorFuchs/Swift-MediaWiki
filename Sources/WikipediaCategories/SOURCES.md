# Where the categories come from

| File | Wiki | From | Levels below it | Categories | Dump of 26 December 2026 |
| --- | --- | --- | --- | --- | --- |
| `de.txt` | German Wikipedia | `!Hauptkategorie`, without the branch `!Wikipedia` | 4 | 11,853 | [dewiki](https://dumps.wikimedia.org/other/categoriesrdf/20261226/) |
| `en.txt` | English Wikipedia | `Main topic classifications` | 3 | 11,672 | [enwiki](https://dumps.wikimedia.org/other/categoriesrdf/20261226/) |

The English topics begin right below their root, the German ones a level further down. So three levels in English reach about as far as four in German. Hidden categories are left out. [category-snapshot.py](../../Tools/category-snapshot.py) made the files and shows how to make newer ones.

The names and their order are the work of the authors of Wikipedia, under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). The first line of each file has its date.
