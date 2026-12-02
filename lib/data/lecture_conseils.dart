// Ce qui remplit les conseils, depuis ce que l'application a chargé.
//
// Séparé de `lib/core/conseils.dart` à dessein : le calcul des conseils
// reste une fonction pure, éprouvable au banc d'essai, et c'est ici — et
// ici seulement — qu'on décide quelle donnée mérite d'y entrer.

import '../core/conseils.dart';
import '../core/constantes.dart';
import '../core/format.dart';
import '../models/modeles.dart';
import 'etat.dart';

/// Rassemble ce que l'on sait de la ferme sur [periode].
///
/// Seules les saisies VALIDÉES entrent dans les conseils d'argent : un
/// prix plancher bâti sur des dépenses que personne n'a encore reconnues
/// ferait refuser de bonnes ventes.
EtatFerme etatFerme(Etat etat, Periode periode, {String? fermeId}) {
  final portee = fermeId ?? (etat.estAdmin ? null : etat.maFermeId);
  bool deLaFerme(String f) => portee == null || f == portee;
  bool dedans(DateTime? d) =>
      d != null && !d.isBefore(periode.debut) && d.isBefore(periode.fin);

  final prods = etat.productions
      .where((p) =>
          p.statut == Statut.valide && deLaFerme(p.fermeId) && dedans(p.date))
      .toList();

  final depenses = etat.depenses
      .where((d) =>
          d.statut == Statut.valide && deLaFerme(d.fermeId) && dedans(d.date))
      .toList();

  final recettes = etat.recettes
      .where((r) =>
          r.statut == Statut.valide && deLaFerme(r.fermeId) && dedans(r.date))
      .toList();

  // Le plus gros poste de dépense : c'est la première chose qu'on
  // regarde quand la ferme perd de l'argent.
  final parCategorie = <String, int>{};
  for (final d in depenses) {
    parCategorie[d.categorie] = (parCategorie[d.categorie] ?? 0) + d.montant;
  }
  String? plusGros;
  var montantPlusGros = 0;
  parCategorie.forEach((cle, montant) {
    if (montant > montantPlusGros) {
      plusGros = cle;
      montantPlusGros = montant;
    }
  });

  // L'aliment ne se compte qu'en kilos : un sac, un bidon ou « 1 lot »
  // ne disent rien d'une consommation journalière.
  final kilosConsommes = depenses
      .where((d) =>
          d.categorie == 'aliment' && d.unite.toLowerCase().startsWith('kg'))
      .fold<double>(0, (s, d) => s + d.quantite);

  final kilosEnStock = etat.stocks
      .where((s) =>
          deLaFerme(s.fermeId) && s.nom.toLowerCase().contains('aliment'))
      .fold<double>(0, (s, x) => s + x.quantite);

  // Les ventes de la semaine, pour savoir à quelle vitesse le stock
  // d'alvéoles s'écoule.
  final il7j = aujourdhui().subtract(const Duration(days: 6));
  final ventes7j = etat.ventes
      .where((v) =>
          deLaFerme(v.fermeId) && v.date != null && !v.date!.isBefore(il7j))
      .fold<int>(0, (s, v) => s + v.nbAlveoles);

  // Le prix moyen auquel l'alvéole est réellement partie, et non le
  // prix affiché au catalogue.
  final ventesPeriode = etat.ventes
      .where((v) => deLaFerme(v.fermeId) && dedans(v.date))
      .toList();
  final alveolesVendues =
      ventesPeriode.fold<int>(0, (s, v) => s + v.nbAlveoles);
  final montantVendu = ventesPeriode.fold<int>(0, (s, v) => s + v.montant);

  return EtatFerme(
    joursObserves: periode.nbJours,
    joursAvecSaisie: prods.map((p) => iso(p.date ?? aujourdhui())).toSet().length,
    oeufsValides: prods.fold<int>(0, (s, p) => s + p.oeufs),
    depenses: depenses.fold<int>(0, (s, d) => s + d.montant),
    recettes: recettes.fold<int>(0, (s, r) => s + r.montant),
    plusGrossePoste: plusGros,
    montantPlusGrossePoste: montantPlusGros,
    stockAlveoles: etat.stock.reste,
    alveolesVendues7j: ventes7j,
    prixMoyenAlveole:
        alveolesVendues > 0 ? (montantVendu / alveolesVendues).round() : 0,
    kilosAlimentEnStock: kilosEnStock,
    kilosAlimentConsommes: kilosConsommes,
    // Le carnet déduit les versements partiels ; la somme des factures
    // impayées, non. C'est le carnet qui dit le vrai reste dû.
    // Bornés à la ferme regardée : chez l'administrateur, le conseil
    // mélangeait l'argent de toutes les fermes alors que l'écran n'en
    // montrait qu'une.
    impayes: etat.carnet
        .where((l) => deLaFerme(l.fermeId))
        .fold<int>(0, (s, l) => s + l.reste),
    clientsQuiDoivent: etat.carnet
        .where((l) => l.reste > 0 && deLaFerme(l.fermeId))
        .length,
    alveolesPromises: etat.commandes
        .where((c) => c.attend && deLaFerme(c.fermeId))
        .fold<int>(0, (s, c) => s + c.nbAlveoles),
    commandesEnRetard: etat.commandes
        .where((c) =>
            c.attend && deLaFerme(c.fermeId) && c.enRetard(aujourdhui()))
        .length,
  );
}
