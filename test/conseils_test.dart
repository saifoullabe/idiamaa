// Le banc d'essai des conseils.
//
// L'éleveur AGIT sur ces phrases : il achète des sacs d'aliment, il
// fixe un prix de vente, il appelle un client. Un conseil faux coûte
// donc de l'argent réel — ce banc vérifie surtout que l'application se
// TAIT quand elle ne sait pas, et qu'elle ne confond jamais « pas de
// données » avec « tout va bien ».

import 'package:flutter_test/flutter_test.dart';
import 'package:idiama_agro/core/conseils.dart';

/// Une ferme qui tourne normalement : 30 jours, 25 journées saisies,
/// 2 000 poules à 75 %, dépenses et recettes cohérentes.
EtatFerme normale({
  int joursAvecSaisie = 25,
  int oeufsValides = 45000,
  int depenses = 30000000,
  int recettes = 36000000,
  int prixMoyenAlveole = 24000,
  int stockAlveoles = 0,
  int alveolesVendues7j = 350,
  double kilosAlimentEnStock = 0,
  double kilosAlimentConsommes = 0,
  int impayes = 0,
  int clientsQuiDoivent = 0,
  int alveolesPromises = 0,
  int commandesEnRetard = 0,
}) =>
    EtatFerme(
      joursObserves: 30,
      joursAvecSaisie: joursAvecSaisie,
      oeufsValides: oeufsValides,
      depenses: depenses,
      recettes: recettes,
      plusGrossePoste: 'aliment',
      montantPlusGrossePoste: 20000000,
      stockAlveoles: stockAlveoles,
      alveolesVendues7j: alveolesVendues7j,
      prixMoyenAlveole: prixMoyenAlveole,
      kilosAlimentEnStock: kilosAlimentEnStock,
      kilosAlimentConsommes: kilosAlimentConsommes,
      impayes: impayes,
      clientsQuiDoivent: clientsQuiDoivent,
      alveolesPromises: alveolesPromises,
      commandesEnRetard: commandesEnRetard,
    );

bool porte(List<Conseil> l, String cle) => l.any((c) => c.cle == cle);
Conseil trouve(List<Conseil> l, String cle) => l.firstWhere((c) => c.cle == cle);

void main() {
  group('Le coût de revient', () {
    test('se calcule sur les œufs et les dépenses', () {
      // 30 000 000 GNF pour 45 000 œufs = 666,67 GNF l'œuf, × 30 = 20 000.
      expect(coutParAlveole(normale()), 20000);
    });

    test('se tait sur trop peu de journées saisies', () {
      // LE garde-fou : sur trois jours, un seul achat d'aliment donnerait
      // un coût de revient dix fois trop grand, et l'application aurait
      // conseillé de refuser des ventes parfaitement bonnes.
      expect(coutParAlveole(normale(joursAvecSaisie: 3)), isNull);
      expect(coutParAlveole(normale(joursAvecSaisie: 9)), isNull);
      expect(coutParAlveole(normale(joursAvecSaisie: 10)), isNotNull);
    });

    test('se tait sans œufs ou sans dépenses', () {
      expect(coutParAlveole(normale(oeufsValides: 0)), isNull);
      expect(coutParAlveole(normale(depenses: 0)), isNull);
    });
  });

  group('Le prix plancher', () {
    test('est annoncé avec la marge quand on vend au-dessus', () {
      final l = conseils(normale(prixMoyenAlveole: 24000));
      expect(porte(l, 'prix_plancher'), isTrue);
      expect(porte(l, 'prix_a_perte'), isFalse);
      final c = trouve(l, 'prix_plancher');
      expect(c.titre.contains('20'), isTrue);
      expect(c.texte.contains('4'), isTrue, reason: 'la marge doit apparaître');
    });

    test('devient une alerte quand on vend en dessous', () {
      final l = conseils(normale(prixMoyenAlveole: 18000));
      expect(porte(l, 'prix_a_perte'), isTrue);
      expect(trouve(l, 'prix_a_perte').urgence, Urgence.aFaire);
      // 20 000 − 18 000 = 2 000 perdus par alvéole.
      expect(trouve(l, 'prix_a_perte').texte.contains('2'), isTrue);
    });

    test('ne juge pas le prix quand rien n\'a été vendu', () {
      final l = conseils(normale(prixMoyenAlveole: 0));
      expect(porte(l, 'prix_a_perte'), isFalse);
      expect(porte(l, 'prix_plancher'), isTrue);
    });

    test('ne conseille aucun prix sans coût de revient fiable', () {
      final l = conseils(normale(joursAvecSaisie: 4, prixMoyenAlveole: 1));
      expect(porte(l, 'prix_plancher'), isFalse);
      expect(porte(l, 'prix_a_perte'), isFalse);
    });
  });

  group('L\'aliment', () {
    test('compte les jours de réserve au rythme réel', () {
      // 3 000 kg sur 30 jours = 100 kg/jour ; 900 kg en stock = 9 jours.
      final f = normale(kilosAlimentConsommes: 3000, kilosAlimentEnStock: 900);
      expect(joursDAliment(f), 9);
    });

    test('alerte sous trois semaines, presse sous une semaine', () {
      final large = normale(kilosAlimentConsommes: 3000, kilosAlimentEnStock: 2000);
      expect(joursDAliment(large), 20);
      expect(trouve(conseils(large), 'aliment').urgence, Urgence.aSurveiller);

      final court = normale(kilosAlimentConsommes: 3000, kilosAlimentEnStock: 500);
      expect(trouve(conseils(court), 'aliment').urgence, Urgence.aFaire);
    });

    test('se tait quand la réserve est confortable', () {
      final f = normale(kilosAlimentConsommes: 3000, kilosAlimentEnStock: 6000);
      expect(porte(conseils(f), 'aliment'), isFalse);
    });

    test('se tait quand aucun achat en kilos n\'a été saisi', () {
      expect(joursDAliment(normale(kilosAlimentEnStock: 500)), isNull);
      expect(porte(conseils(normale(kilosAlimentEnStock: 500)), 'aliment'),
          isFalse);
    });

    test('dit combien il en faut pour tenir un mois', () {
      final f = normale(kilosAlimentConsommes: 3000, kilosAlimentEnStock: 900);
      // 100 kg/jour × 30 = 3 000, moins 900 en stock = 2 100 kg à acheter.
      expect(trouve(conseils(f), 'aliment').texte.contains('2'), isTrue);
    });
  });

  group('Les œufs qui dorment', () {
    test('comptent les jours au rythme des ventes', () {
      // 350 vendues en 7 jours = 50/jour ; 1 000 en stock = 20 jours.
      final f = normale(stockAlveoles: 1000, alveolesVendues7j: 350);
      expect(joursDeStock(f), 20);
      expect(porte(conseils(f), 'stock_dort'), isTrue);
    });

    test('se taisent quand le stock part vite', () {
      final f = normale(stockAlveoles: 200, alveolesVendues7j: 350);
      expect(joursDeStock(f), 4);
      expect(porte(conseils(f), 'stock_dort'), isFalse);
    });

    test('se taisent quand rien ne se vend — on ne divise pas par zéro', () {
      final f = normale(stockAlveoles: 1000, alveolesVendues7j: 0);
      expect(joursDeStock(f), isNull);
      expect(porte(conseils(f), 'stock_dort'), isFalse);
    });

    test('pressent quand le stock dort depuis trois semaines', () {
      final f = normale(stockAlveoles: 2000, alveolesVendues7j: 350);
      expect(trouve(conseils(f), 'stock_dort').urgence, Urgence.aFaire);
    });
  });

  group('L\'argent dû', () {
    test('est réclamé dès qu\'un client doit quelque chose', () {
      final l = conseils(normale(impayes: 500000, clientsQuiDoivent: 1));
      expect(porte(l, 'impayes'), isTrue);
      expect(trouve(l, 'impayes').urgence, Urgence.aFaire);
      expect(trouve(l, 'impayes').texte.contains('Un client'), isTrue);
    });

    test('se dit au pluriel quand ils sont plusieurs', () {
      final l = conseils(normale(impayes: 500000, clientsQuiDoivent: 3));
      expect(trouve(l, 'impayes').texte.contains('3 clients'), isTrue);
    });

    test('se tait quand tout est payé', () {
      expect(porte(conseils(normale()), 'impayes'), isFalse);
    });
  });

  group('Les commandes', () {
    test('une commande en retard presse', () {
      final l = conseils(normale(commandesEnRetard: 1));
      expect(porte(l, 'commandes_retard'), isTrue);
      expect(trouve(l, 'commandes_retard').urgence, Urgence.aFaire);
      expect(trouve(l, 'commandes_retard').titre.contains('Une commande'),
          isTrue);
    });

    test('plusieurs se disent au pluriel', () {
      final l = conseils(normale(commandesEnRetard: 3));
      expect(trouve(l, 'commandes_retard').titre.contains('3 commandes'),
          isTrue);
    });

    test('rien en retard, rien à dire', () {
      expect(porte(conseils(normale()), 'commandes_retard'), isFalse);
    });

    test('on avertit quand on a promis plus qu’on n’a', () {
      // LE piège du commerce : vendre deux fois les mêmes œufs.
      final l = conseils(normale(alveolesPromises: 900, stockAlveoles: 400));
      expect(porte(l, 'promis_trop'), isTrue);
      expect(trouve(l, 'promis_trop').titre.contains('500'), isTrue,
          reason: 'le manque doit être chiffré');
    });

    test('rien à dire quand le stock couvre les promesses', () {
      final l = conseils(normale(alveolesPromises: 300, stockAlveoles: 400));
      expect(porte(l, 'promis_trop'), isFalse);
    });

    test('rien promis, aucun avertissement', () {
      final l = conseils(normale(alveolesPromises: 0, stockAlveoles: 0));
      expect(porte(l, 'promis_trop'), isFalse);
    });
  });

  group('La marge de la ferme', () {
    test('annonce le bénéfice', () {
      final l = conseils(normale(recettes: 36000000, depenses: 30000000));
      expect(porte(l, 'benefice'), isTrue);
      expect(porte(l, 'perte'), isFalse);
    });

    test('annonce la perte et nomme le plus gros poste', () {
      final l = conseils(normale(recettes: 20000000, depenses: 30000000));
      expect(porte(l, 'perte'), isTrue);
      expect(trouve(l, 'perte').texte.contains('Alimentation'), isTrue,
          reason: 'le poste doit être écrit en toutes lettres');
    });

    test('ne juge pas la marge sur trop peu de journées', () {
      final l = conseils(normale(joursAvecSaisie: 5, recettes: 0));
      expect(porte(l, 'perte'), isFalse);
      expect(porte(l, 'benefice'), isFalse);
    });
  });

  group('Quand l\'application ne sait rien', () {
    test('elle le dit, au lieu de laisser un écran vide', () {
      final l = conseils(const EtatFerme());
      expect(l.length, 1);
      expect(l.first.cle, 'pas_assez');
      expect(l.first.titre.contains('Pas encore'), isTrue);
    });

    test('elle dit combien de journées il manque', () {
      final l = conseils(const EtatFerme(joursAvecSaisie: 4));
      expect(l.first.texte.contains('4'), isTrue);
    });

    test('une ferme neuve ne reçoit jamais « tout va bien »', () {
      for (final c in conseils(const EtatFerme())) {
        expect(c.urgence, isNot(Urgence.aFaire),
            reason: 'rien à faire ne doit pas presser');
      }
    });
  });

  group('La forme des conseils', () {
    test('les gestes à faire passent avant les constats', () {
      final l = conseils(normale(
        prixMoyenAlveole: 18000,
        impayes: 500000,
        clientsQuiDoivent: 2,
        recettes: 40000000,
      ));
      expect(l.first.urgence, Urgence.aFaire);
      for (var i = 1; i < l.length; i++) {
        expect(l[i].urgence.index >= l[i - 1].urgence.index, isTrue,
            reason: 'l’ordre d’urgence est cassé');
      }
    });

    test('chaque conseil dit d\'où vient son chiffre', () {
      final tous = [
        ...conseils(normale(
            prixMoyenAlveole: 18000,
            impayes: 1,
            clientsQuiDoivent: 1,
            stockAlveoles: 2000,
            kilosAlimentConsommes: 3000,
            kilosAlimentEnStock: 100)),
        ...conseils(const EtatFerme()),
      ];
      for (final c in tous) {
        expect(c.source.trim().isNotEmpty, isTrue, reason: c.cle);
        expect(c.titre.trim().isNotEmpty, isTrue, reason: c.cle);
        expect(c.texte.trim().isNotEmpty, isTrue, reason: c.cle);
      }
    });

    test('aucune clé n\'apparaît deux fois', () {
      final l = conseils(normale(
          prixMoyenAlveole: 18000,
          impayes: 1,
          clientsQuiDoivent: 1,
          stockAlveoles: 2000,
          kilosAlimentConsommes: 3000,
          kilosAlimentEnStock: 100,
          recettes: 1));
      expect(l.map((c) => c.cle).toSet().length, l.length);
    });

    test('les nombres sont écrits à la française, sans point décimal', () {
      final l = conseils(normale(
          prixMoyenAlveole: 18000,
          kilosAlimentConsommes: 3000,
          kilosAlimentEnStock: 900));
      for (final c in l) {
        expect(RegExp(r'\d\.\d').hasMatch(c.texte), isFalse,
            reason: '${c.cle} : point décimal anglais dans « ${c.texte} »');
        expect(RegExp(r'\d\.\d').hasMatch(c.titre), isFalse, reason: c.cle);
      }
    });

    test('aucun nombre absurde ne sort : ni NaN, ni infini', () {
      final tordues = [
        const EtatFerme(joursObserves: 0, joursAvecSaisie: 30, oeufsValides: 1, depenses: 1),
        normale(oeufsValides: 1, depenses: 999999999),
        normale(alveolesVendues7j: 1, stockAlveoles: 999999),
        normale(kilosAlimentConsommes: 0.0001, kilosAlimentEnStock: 999999),
      ];
      for (final f in tordues) {
        for (final c in conseils(f)) {
          final t = '${c.titre} ${c.texte}';
          expect(t.contains('NaN'), isFalse, reason: t);
          expect(t.contains('Infinity'), isFalse, reason: t);
          // Un trait d'union COLLÉ À UN CHIFFRE : le signe moins doit
          // être « − ». Les mots composés — « vérifiez-le », « celui-ci »
          // — n'ont évidemment rien à se reprocher.
          expect(RegExp(r'-\d').hasMatch(t), isFalse,
              reason: 'le signe moins doit être « − », pas un trait : $t');
        }
      }
    });
  });
}
