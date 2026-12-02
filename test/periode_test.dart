// Le banc d'essai des périodes : jour, semaine, mois, année, et deux
// dates au choix.
//
// L'arithmétique des dates se trompe toujours aux bords — le 1ᵉʳ du
// mois, le 1ᵉʳ janvier, le 29 février. Et une borne de fin fausse d'une
// journée suffit à diviser 31 jours de dépenses par 30 jours d'œufs.
//
// Règle tenue partout, ici comme dans la base : `debut` est compris,
// `fin` est EXCLU.

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:idiama_agro/core/format.dart';

void main() {
  // La meme initialisation que main.dart : sans elle, ecrire une date
  // en francais jette, et le banc ne refleterait pas l'application.
  setUpAll(() => initializeDateFormatting('fr_FR', null));

  group('Le jour', () {
    test('couvre une seule journée', () {
      final p = Periode.duJour(DateTime(2026, 12, 2));
      expect(p.debut, DateTime(2026, 12, 2));
      expect(p.fin, DateTime(2026, 12, 3));
      expect(p.nbJours, 1);
      expect(p.dernierJour, DateTime(2026, 12, 2));
    });

    test('oublie l\'heure', () {
      final p = Periode.duJour(DateTime(2026, 12, 2, 17, 48));
      expect(p.debut, DateTime(2026, 12, 2));
      expect(p.nbJours, 1);
    });

    test('se compare à la veille', () {
      final p = Periode.duJour(DateTime(2027, 1, 1)).precedente;
      expect(p.debut, DateTime(2026, 12, 31));
      expect(p.fin, DateTime(2027, 1, 1));
      expect(p.nbJours, 1);
    });
  });

  group('La semaine', () {
    test('couvre sept journées, la journée du jour comprise', () {
      final p = Periode.semaine(DateTime(2026, 12, 2));
      expect(p.debut, DateTime(2026, 11, 26));
      expect(p.fin, DateTime(2026, 12, 3));
      expect(p.nbJours, 7);
    });

    test('se compare aux sept jours d\'avant, sans les chevaucher', () {
      final p = Periode.semaine(DateTime(2026, 12, 2));
      final avant = p.precedente;
      expect(avant.nbJours, 7);
      expect(avant.fin, p.debut, reason: 'les deux semaines se chevauchent');
      expect(avant.debut, DateTime(2026, 11, 19));
    });

    test('traverse un changement d\'année sans se casser', () {
      final p = Periode.semaine(DateTime(2027, 1, 2));
      expect(p.debut, DateTime(2026, 12, 27));
      expect(p.nbJours, 7);
    });
  });

  group('Le mois', () {
    test('va du premier au dernier jour, quelle que soit sa longueur', () {
      expect(Periode.mois(DateTime(2026, 12, 15)).nbJours, 31);
      expect(Periode.mois(DateTime(2026, 11, 15)).nbJours, 30);
      expect(Periode.mois(DateTime(2026, 2, 15)).nbJours, 28);
      // 2028 est bissextile : le mois en compte 29.
      expect(Periode.mois(DateTime(2028, 2, 15)).nbJours, 29);
    });

    test('le 1ᵉʳ du mois, la période commence bien ce jour-là', () {
      final p = Periode.mois(DateTime(2026, 12, 1));
      expect(p.debut, DateTime(2026, 12, 1));
      expect(p.dernierJour, DateTime(2026, 12, 31));
    });

    test('se compare au mois passé, pas aux trente jours passés', () {
      final p = Periode.mois(DateTime(2026, 3, 10)).precedente;
      expect(p.debut, DateTime(2026, 2, 1));
      expect(p.fin, DateTime(2026, 3, 1));
      expect(p.nbJours, 28, reason: 'février doit garder ses 28 jours');
    });

    test('janvier se compare à décembre de l\'année d\'avant', () {
      final p = Periode.mois(DateTime(2027, 1, 20)).precedente;
      expect(p.debut, DateTime(2026, 12, 1));
      expect(p.fin, DateTime(2027, 1, 1));
      expect(p.nbJours, 31);
    });
  });

  group('L\'année', () {
    test('va du 1ᵉʳ janvier au 31 décembre', () {
      final p = Periode.annee(DateTime(2026, 7, 4));
      expect(p.debut, DateTime(2026, 1, 1));
      expect(p.fin, DateTime(2027, 1, 1));
      expect(p.dernierJour, DateTime(2026, 12, 31));
      expect(p.nbJours, 365);
    });

    test('une année bissextile en compte 366', () {
      expect(Periode.annee(DateTime(2028, 7, 4)).nbJours, 366);
    });

    test('se compare à l\'année d\'avant', () {
      final p = Periode.annee(DateTime(2026, 7, 4)).precedente;
      expect(p.debut, DateTime(2025, 1, 1));
      expect(p.fin, DateTime(2026, 1, 1));
    });
  });

  group('Deux dates au choix', () {
    test('le dernier jour choisi est COMPRIS dans la période', () {
      // Le piège : l'éleveur choisit « du 1er au 5 » et attend cinq
      // journées, pas quatre.
      final p = Periode.choisie(DateTime(2026, 12, 1), DateTime(2026, 12, 5));
      expect(p.nbJours, 5);
      expect(p.debut, DateTime(2026, 12, 1));
      expect(p.fin, DateTime(2026, 12, 6));
      expect(p.dernierJour, DateTime(2026, 12, 5));
    });

    test('un seul jour choisi fait une journée', () {
      final p = Periode.choisie(DateTime(2026, 12, 2), DateTime(2026, 12, 2));
      expect(p.nbJours, 1);
    });

    test('oublie l\'heure des deux bornes', () {
      final p = Periode.choisie(
          DateTime(2026, 12, 1, 23, 59), DateTime(2026, 12, 5, 0, 1));
      expect(p.debut, DateTime(2026, 12, 1));
      expect(p.fin, DateTime(2026, 12, 6));
    });

    test('se compare à la même durée juste avant', () {
      final p = Periode.choisie(DateTime(2026, 12, 1), DateTime(2026, 12, 5));
      final avant = p.precedente;
      expect(avant.nbJours, 5);
      expect(avant.fin, p.debut);
      expect(avant.debut, DateTime(2026, 11, 26));
    });
  });

  group('Ce qui est écrit à l\'écran', () {
    test('chaque période a son titre et son bouton', () {
      expect(Periode.duJour(DateTime(2026, 12, 2)).titre, 'Aujourd’hui');
      expect(Periode.semaine(DateTime(2026, 12, 2)).titre, '7 derniers jours');
      expect(Periode.mois(DateTime(2026, 12, 2)).titre, 'Ce mois');
      expect(Periode.annee(DateTime(2026, 12, 2)).titre, 'Cette année');
      expect(Periode.duJour(DateTime(2026, 12, 2)).bouton, 'Jour');
      expect(Periode.annee(DateTime(2026, 12, 2)).bouton, 'Année');
    });

    test('deux dates choisies se disent en toutes lettres', () {
      final p = Periode.choisie(DateTime(2026, 12, 1), DateTime(2026, 12, 5));
      expect(p.titre, 'Du 01/12/2026 au 05/12/2026');
      expect(p.bouton, 'Dates');
    });

    test('aucune période ne rend une durée nulle ou négative', () {
      for (final p in [
        Periode.duJour(DateTime(2026, 12, 2)),
        Periode.semaine(DateTime(2026, 12, 2)),
        Periode.mois(DateTime(2026, 12, 2)),
        Periode.annee(DateTime(2026, 12, 2)),
        Periode.choisie(DateTime(2026, 12, 2), DateTime(2026, 12, 2)),
      ]) {
        expect(p.nbJours > 0, isTrue, reason: '${p.cle} : ${p.nbJours} jours');
        expect(p.fin.isAfter(p.debut), isTrue, reason: p.cle);
        expect(p.precedente.nbJours > 0, isTrue, reason: '${p.cle} précédente');
      }
    });
  });
}
