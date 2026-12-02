// Ce que la ferme devrait faire, et pourquoi.
//
// L'application sait déjà surveiller le cheptel : chute de ponte,
// mortalité, vaccins en retard. Elle ne disait rien de l'ARGENT ni de
// la décision à prendre — à quel prix ne plus descendre, quand racheter
// l'aliment, qui doit encore payer.
//
// DEUX RÈGLES TENUES ICI, SANS EXCEPTION
//
// 1. Aucun conseil sans de quoi le fonder. Un conseil bâti sur trois
//    jours de saisie se tait : mieux vaut aucun conseil qu'un mauvais,
//    parce que l'éleveur agit dessus — il achète, il fixe un prix, il
//    appelle un client.
// 2. Chaque conseil dit D'OÙ VIENT son chiffre. Sans cela, personne ne
//    peut le vérifier, donc personne ne le croit longtemps.
//
// Tout est calculé ici, en fonctions pures, pour être éprouvé au banc
// d'essai — voir test/conseils_test.dart.

import 'constantes.dart';

enum Urgence { aFaire, aSurveiller, bonASavoir }

class Conseil {
  /// Ce qu'il faut faire, en une phrase.
  final String titre;

  /// Pourquoi, avec les chiffres.
  final String texte;

  /// D'où vient le chiffre, pour qu'on puisse le vérifier.
  final String source;

  final Urgence urgence;

  /// Une clé stable, pour ne pas montrer deux fois le même conseil.
  final String cle;

  const Conseil({
    required this.cle,
    required this.titre,
    required this.texte,
    required this.source,
    required this.urgence,
  });
}

/// Ce que l'on sait de la ferme au moment de conseiller.
///
/// Des nombres simples et non des objets de la base : le calcul reste
/// éprouvable au banc, et il ne peut pas aller chercher en douce une
/// donnée dont il n'a pas vérifié la solidité.
class EtatFerme {
  /// Sur la période de référence (30 jours en usage courant).
  final int joursObserves;

  /// Journées où un ramassage a été saisi et validé.
  final int joursAvecSaisie;

  /// Œufs validés sur la période.
  final int oeufsValides;

  /// Dépenses validées sur la période.
  final int depenses;

  /// Recettes validées sur la période.
  final int recettes;

  /// La plus grosse catégorie de dépense, et son montant.
  final String? plusGrossePoste;
  final int montantPlusGrossePoste;

  /// Alvéoles en stock aujourd'hui, et alvéoles vendues sur 7 jours.
  final int stockAlveoles;
  final int alveolesVendues7j;

  /// Le prix moyen auquel l'alvéole est partie sur la période.
  final int prixMoyenAlveole;

  /// Aliment : kilos en stock, et kilos consommés sur la période.
  final double kilosAlimentEnStock;
  final double kilosAlimentConsommes;

  /// Argent dû par les clients, et combien de clients le doivent.
  final int impayes;
  final int clientsQuiDoivent;

  /// Alvéoles promises par des commandes pas encore livrées, et
  /// combien de ces commandes ont dépassé leur jour de livraison.
  final int alveolesPromises;
  final int commandesEnRetard;

  const EtatFerme({
    this.joursObserves = 30,
    this.joursAvecSaisie = 0,
    this.oeufsValides = 0,
    this.depenses = 0,
    this.recettes = 0,
    this.plusGrossePoste,
    this.montantPlusGrossePoste = 0,
    this.stockAlveoles = 0,
    this.alveolesVendues7j = 0,
    this.prixMoyenAlveole = 0,
    this.kilosAlimentEnStock = 0,
    this.kilosAlimentConsommes = 0,
    this.impayes = 0,
    this.clientsQuiDoivent = 0,
    this.alveolesPromises = 0,
    this.commandesEnRetard = 0,
  });
}

/// Le coût de revient d'une alvéole, ou null quand on ne peut pas le
/// savoir.
///
/// Il faut des œufs ET des dépenses sur une durée qui veut dire quelque
/// chose. Sur trois jours, un seul achat d'aliment donnerait un coût de
/// revient dix fois trop grand, et le conseil de prix qui en découle
/// ferait refuser des ventes parfaitement bonnes.
int? coutParAlveole(EtatFerme f) {
  if (f.oeufsValides <= 0 || f.depenses <= 0) return null;
  if (f.joursAvecSaisie < 10) return null;
  return (f.depenses / f.oeufsValides * oeufsParAlveole).round();
}

/// Dans combien de jours l'aliment sera épuisé, ou null si on ne
/// consomme rien de mesurable.
int? joursDAliment(EtatFerme f) {
  if (f.kilosAlimentConsommes <= 0 || f.joursObserves <= 0) return null;
  final parJour = f.kilosAlimentConsommes / f.joursObserves;
  if (parJour <= 0) return null;
  return (f.kilosAlimentEnStock / parJour).floor();
}

/// Dans combien de jours le stock d'alvéoles sera écoulé au rythme des
/// ventes, ou null quand rien ne se vend.
int? joursDeStock(EtatFerme f) {
  if (f.alveolesVendues7j <= 0 || f.stockAlveoles <= 0) return null;
  final parJour = f.alveolesVendues7j / 7;
  return (f.stockAlveoles / parJour).floor();
}

/// Les conseils, du plus urgent au moins pressant.
List<Conseil> conseils(EtatFerme f) {
  final liste = <Conseil>[];

  // ── 1. Le prix plancher ────────────────────────────────────────────
  // La question qu'un éleveur se pose chaque semaine : à quel prix
  // puis-je descendre sans perdre d'argent ?
  final cout = coutParAlveole(f);
  if (cout != null) {
    final source = 'Vos ${_gnf(f.depenses)} de dépenses validées rapportés '
        'aux ${_nb(f.oeufsValides)} œufs validés des '
        '${f.joursObserves} derniers jours.';
    if (f.prixMoyenAlveole > 0 && f.prixMoyenAlveole < cout) {
      liste.add(Conseil(
        cle: 'prix_a_perte',
        titre: 'Vous vendez l’alvéole à perte',
        texte: 'Une alvéole vous coûte ${_gnf(cout)} à produire, et vous la '
            'vendez ${_gnf(f.prixMoyenAlveole)} en moyenne — soit '
            '${_gnf(cout - f.prixMoyenAlveole)} perdus sur chacune. '
            'Ne descendez plus sous ${_gnf(cout)}.',
        source: source,
        urgence: Urgence.aFaire,
      ));
    } else {
      liste.add(Conseil(
        cle: 'prix_plancher',
        titre: 'Votre prix plancher : ${_gnf(cout)} l’alvéole',
        texte: f.prixMoyenAlveole > 0
            ? 'C’est ce qu’une alvéole vous coûte à produire. Vous la vendez '
                '${_gnf(f.prixMoyenAlveole)} en moyenne, soit '
                '${_gnf(f.prixMoyenAlveole - cout)} de marge. En dessous de '
                '${_gnf(cout)}, vous travaillez à perte.'
            : 'C’est ce qu’une alvéole vous coûte à produire. En dessous de '
                'ce prix, vous travaillez à perte.',
        source: source,
        urgence: Urgence.bonASavoir,
      ));
    }
  }

  // ── 2. L'aliment ───────────────────────────────────────────────────
  // Une rupture d'aliment fait chuter la ponte en deux jours, et le lot
  // met des semaines à revenir. C'est la panne la plus chère de toutes.
  final jAliment = joursDAliment(f);
  if (jAliment != null && jAliment <= 21) {
    final parJour = f.kilosAlimentConsommes / f.joursObserves;
    final pourUnMois = (parJour * 30 - f.kilosAlimentEnStock).ceil();
    liste.add(Conseil(
      cle: 'aliment',
      titre: jAliment <= 3
          ? 'L’aliment manque dans $jAliment jour${jAliment > 1 ? 's' : ''}'
          : 'Commandez l’aliment : $jAliment jours de réserve',
      texte: 'Vous consommez ${_kg(parJour)} par jour et il vous reste '
          '${_kg(f.kilosAlimentEnStock)}. Pour tenir un mois, il en faut '
          '${_kg(pourUnMois > 0 ? pourUnMois.toDouble() : 0)} de plus. '
          'Une rupture fait chuter la ponte en deux jours, et le lot met '
          'des semaines à revenir.',
      source: 'Vos achats d’aliment en kilos et votre stock « Aliment », '
          'sur ${f.joursObserves} jours.',
      urgence: jAliment <= 7 ? Urgence.aFaire : Urgence.aSurveiller,
    ));
  }

  // ── 3. Les œufs qui dorment ────────────────────────────────────────
  // Un œuf perd sa fraîcheur. Un stock qui grossit pendant que les
  // ventes stagnent, c'est de l'argent qui va se casser.
  final jStock = joursDeStock(f);
  if (jStock != null && jStock >= 10) {
    liste.add(Conseil(
      cle: 'stock_dort',
      titre: '${_nb(f.stockAlveoles)} alvéoles dorment en stock',
      texte: 'Au rythme des ventes de la semaine, il faudrait $jStock jours '
          'pour les écouler. Les œufs perdent leur fraîcheur : cherchez un '
          'acheteur, ou baissez le prix avant de les perdre.',
      source: 'Votre stock d’alvéoles et les ${_nb(f.alveolesVendues7j)} '
          'alvéoles vendues ces 7 derniers jours.',
      urgence: jStock >= 21 ? Urgence.aFaire : Urgence.aSurveiller,
    ));
  }

  // ── 4. L'argent qu'on vous doit ────────────────────────────────────
  if (f.impayes > 0 && f.clientsQuiDoivent > 0) {
    liste.add(Conseil(
      cle: 'impayes',
      titre: '${_gnf(f.impayes)} à recouvrer',
      texte: f.clientsQuiDoivent == 1
          ? 'Un client n’a pas encore payé sa facture. Cet argent est à vous : '
              'il manque dans votre caisse, pas dans la sienne.'
          : '${f.clientsQuiDoivent} clients n’ont pas encore payé leurs '
              'factures. Cet argent est à vous : il manque dans votre caisse, '
              'pas dans la leur.',
      source: 'Les factures marquées « non payée » de vos clients.',
      urgence: Urgence.aFaire,
    ));
  }

  // ── 4 bis. Les commandes ───────────────────────────────────────────
  // Une commande oubliée, c'est un revendeur perdu — et il parle aux
  // autres.
  if (f.commandesEnRetard > 0) {
    liste.add(Conseil(
      cle: 'commandes_retard',
      titre: f.commandesEnRetard == 1
          ? 'Une commande a dépassé son jour de livraison'
          : '${f.commandesEnRetard} commandes ont dépassé leur jour',
      texte: 'Livrez-la, ou prévenez le client. Un revendeur qui attend '
          'sans nouvelle va voir ailleurs, et il en parle aux autres.',
      source: 'Les commandes en attente dont le jour de livraison est passé.',
      urgence: Urgence.aFaire,
    ));
  }

  // Promis contre disponible : sans ce rapprochement, on vend deux fois
  // les mêmes œufs et on se retrouve à décevoir quelqu'un.
  if (f.alveolesPromises > 0 && f.alveolesPromises > f.stockAlveoles) {
    final manque = f.alveolesPromises - f.stockAlveoles;
    liste.add(Conseil(
      cle: 'promis_trop',
      titre: 'Il manque ${_nb(manque)} alvéoles pour les commandes',
      texte: '${_nb(f.alveolesPromises)} alvéoles sont promises et il y en a '
          '${_nb(f.stockAlveoles)} en stock. Les ramassages des prochains '
          'jours combleront peut-être l’écart — sinon, prévenez le client '
          'avant le jour dit, pas après.',
      source: 'Les commandes en attente et votre stock d’alvéoles.',
      urgence: Urgence.aSurveiller,
    ));
  }

  // ── 5. La ferme gagne-t-elle de l'argent ? ─────────────────────────
  // Posé en dernier parce que c'est un constat, pas un geste — mais
  // c'est la question du propriétaire.
  if (f.depenses > 0 && f.joursAvecSaisie >= 10) {
    final marge = f.recettes - f.depenses;
    if (marge < 0) {
      liste.add(Conseil(
        cle: 'perte',
        titre: 'La ferme perd ${_gnf(-marge)} sur la période',
        texte: f.plusGrossePoste != null
            ? '${_gnf(f.recettes)} encaissés contre ${_gnf(f.depenses)} '
                'dépensés. Le plus gros poste est '
                '« ${_poste(f.plusGrossePoste!)} » avec '
                '${_gnf(f.montantPlusGrossePoste)}. Un gros achat exceptionnel '
                '(cheptel, construction) explique parfois tout : vérifiez-le '
                'avant de vous inquiéter.'
            : '${_gnf(f.recettes)} encaissés contre ${_gnf(f.depenses)} '
                'dépensés.',
        source: 'Vos recettes et dépenses validées des '
            '${f.joursObserves} derniers jours.',
        urgence: Urgence.aSurveiller,
      ));
    } else {
      liste.add(Conseil(
        cle: 'benefice',
        titre: 'La ferme dégage ${_gnf(marge)} sur la période',
        texte: '${_gnf(f.recettes)} encaissés pour ${_gnf(f.depenses)} '
            'dépensés.',
        source: 'Vos recettes et dépenses validées des '
            '${f.joursObserves} derniers jours.',
        urgence: Urgence.bonASavoir,
      ));
    }
  }

  // ── 6. Il n'y a pas encore de quoi conseiller ──────────────────────
  // On le DIT, au lieu de laisser un écran vide que personne ne
  // comprend.
  if (liste.isEmpty) {
    liste.add(Conseil(
      cle: 'pas_assez',
      titre: 'Pas encore de quoi vous conseiller',
      texte: f.joursAvecSaisie < 10
          ? 'Il faut une dizaine de journées de ramassage saisies et validées '
              'pour calculer un coût de revient qui veuille dire quelque '
              'chose. Vous en êtes à ${f.joursAvecSaisie}.'
          : 'Saisissez vos dépenses et vos ventes : c’est de là que viennent '
              'le prix plancher et la marge.',
      source: 'Ce que vous avez saisi jusqu’ici.',
      urgence: Urgence.bonASavoir,
    ));
  }

  // Les gestes à faire d'abord, les constats ensuite.
  liste.sort((a, b) => a.urgence.index.compareTo(b.urgence.index));
  return liste;
}

// ── Mise en forme, sans dépendance à intl : ces fonctions tournent
// aussi au banc d'essai, où la locale n'est pas chargée. ──────────────
String _nb(num v) {
  final s = v.round().abs().toString();
  final b = StringBuffer(v < 0 ? '−' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return b.toString();
}

String _gnf(num v) => '${_nb(v)} GNF';

String _kg(num v) => v >= 100 ? '${_nb(v)} kg' : '${v.toStringAsFixed(1).replaceAll('.', ',')} kg';

String _poste(String cle) {
  for (final c in categoriesDepense) {
    if (c.cle == cle) return c.libelle;
  }
  return cle;
}
