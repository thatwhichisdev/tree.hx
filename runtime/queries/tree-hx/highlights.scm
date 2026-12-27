; The bundled diff grammar treats a leading space as context.
((addition) @diff.plus.tree
 (#match? @diff.plus.tree "^[+]  "))
((deletion) @diff.minus.tree
 (#match? @diff.minus.tree "^-  "))
((context) @diff.delta.tree
 (#match? @diff.delta.tree "^ [M~] "))
