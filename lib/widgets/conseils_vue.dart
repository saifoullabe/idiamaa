// L'affichage des conseils de gestion.
//
// Chaque conseil montre son chiffre, et, si on le touche, D'OÙ vient ce
// chiffre. Sans cette dernière ligne, un conseil qui surprend n'est pas
// vérifiable — donc il n'est pas cru, et on cesse de le lire.

import 'package:flutter/material.dart';

import '../core/conseils.dart';
import '../core/theme.dart';

class ListeConseils extends StatefulWidget {
  final List<Conseil> conseils;

  const ListeConseils(this.conseils, {super.key});

  @override
  State<ListeConseils> createState() => _ListeConseilsState();
}

class _ListeConseilsState extends State<ListeConseils> {
  final Set<String> _ouverts = {};

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < widget.conseils.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _carte(context, widget.conseils[i]),
        ],
      ],
    );
  }

  Widget _carte(BuildContext context, Conseil c) {
    final couleur = switch (c.urgence) {
      Urgence.aFaire => Palette.rouge,
      Urgence.aSurveiller => Palette.orFonce,
      Urgence.bonASavoir => Palette.vert,
    };
    final icone = switch (c.urgence) {
      Urgence.aFaire => Icons.priority_high_rounded,
      Urgence.aSurveiller => Icons.visibility_outlined,
      Urgence.bonASavoir => Icons.lightbulb_outline_rounded,
    };
    final ouvert = _ouverts.contains(c.cle);

    return Material(
      color: couleur.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() {
          if (ouvert) {
            _ouverts.remove(c.cle);
          } else {
            _ouverts.add(c.cle);
          }
        }),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 12, 13, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(icone, size: 18, color: couleur),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(c.titre,
                      style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: couleur)),
                ),
                Icon(
                    ouvert
                        ? Icons.expand_less_rounded
                        : Icons.help_outline_rounded,
                    size: 17,
                    color: Theme.of(context).hintColor),
              ]),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(left: 28),
                child: Text(c.texte,
                    style: const TextStyle(fontSize: 13, height: 1.35)),
              ),
              // D'où vient le chiffre. Replié par défaut : l'éleveur veut
              // d'abord savoir quoi faire, et seulement ensuite pourquoi.
              if (ouvert)
                Padding(
                  padding: const EdgeInsets.only(left: 28, top: 8),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.calculate_outlined,
                            size: 14, color: Theme.of(context).hintColor),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(c.source,
                              style: Theme.of(context).textTheme.bodySmall),
                        ),
                      ]),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
