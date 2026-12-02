import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/comparaison.dart';
import '../core/config.dart';
import '../core/constantes.dart';
import '../core/format.dart';
import '../core/localisation.dart';
import '../models/modeles.dart';
import 'api.dart';
import 'lien_fichier.dart';
import 'presence.dart' as suivi;

/// L'état de l'application : qui est connecté, et tout ce qu'il a le
/// droit de voir. Une seule source, rafraîchie d'un coup.
class Etat extends ChangeNotifier {
  Profil? moi;
  bool chargement = false;
  String? erreur;

  List<Ferme> fermes = [];
  List<Profil> personnes = [];
  List<Batiment> batiments = [];
  List<Recette> recettes = [];
  List<Depense> depenses = [];
  List<Production> productions = [];
  List<Depot> depots = [];
  List<Stock> stocks = [];
  List<Signalement> signalements = [];
  List<Rapport> rapports = [];
  List<Photo> photos = [];
  List<Client> clients = [];
  List<Vente> ventes = [];
  List<SortieZone> sorties = [];
  List<Mortalite> mortalites = [];
  List<Vaccination> vaccinations = [];
  List<Pointage> pointages = [];
  List<Pointage> pointagesEnCours = [];
  Pointage? monPointage;
  Map<String, List<String>> articlesPerso = {};

  /// L'effectif vivant de chaque bâtiment, tel que la BASE le compte.
  /// Reste vide tant que sql/17 n'est pas lancé : on retombe alors sur
  /// le calcul local, moins exact mais mieux que zéro partout.
  Map<String, Vivantes> vivants = {};

  /// Le stock d'alvéoles de la ferme, recalculé par la BASE. Voir
  /// sql/18_idiama_stock_oeufs.sql.
  StockOeufs stock = StockOeufs.vide;

  /// Les alvéoles sorties sans être vendues : casse, consommation de la
  /// ferme, dons, œufs mis à couver.
  List<SortieOeufs> sortiesOeufs = [];

  /// Le carnet : ce que chaque client doit, calculé par la BASE.
  List<LigneCarnet> carnet = [];

  /// Les versements reçus des clients.
  List<Versement> versements = [];

  /// Les commandes passées par les clients.
  List<Commande> commandes = [];

  /// Le numéro du tour de lecture. Il augmente à chaque fin de
  /// rafraîchissement, et les écrans qui demandent un calcul à la base
  /// s'en servent pour savoir qu'il faut le redemander. Sans lui, la
  /// même carte affichait « Vivantes 1 950 » rafraîchi et « Ponte 92 % »
  /// calculé sur 2 000, après une déclaration de mortalité.
  int tour = 0;

  bool get connecte => moi != null;
  String get role => moi?.role ?? Role.fermier;
  String? get maFermeId => moi?.fermeId;
  bool get estAdmin => role == Role.admin;
  bool get estGerant => role == Role.gerant;
  bool get estFermier => role == Role.fermier;

  Ferme? get maFerme => maFermeId == null
      ? null
      : fermes.cast<Ferme?>().firstWhere((f) => f?.id == maFermeId,
          orElse: () => null);

  bool get enLigne => monPointage != null;

  /// Le fermier doit avoir pointé son arrivée avant de saisir quoi que ce soit.
  bool get peutSaisir {
    if (moi == null || moi!.suspendu) return false;
    if (estFermier && !enLigne) return false;
    return true;
  }

  String? get raisonBlocage {
    if (moi == null) return 'Non connecté';
    if (moi!.suspendu) return 'Compte suspendu — aucune saisie possible.';
    if (estFermier && !enLigne) {
      return 'Pointez votre arrivée avant de saisir.';
    }
    return null;
  }

  // ── Connexion ──────────────────────────────────────────────────────
  Future<String?> connexion(String login, String motDePasse) async {
    try {
      await Supabase.instance.client.auth.signInWithPassword(
        email: Config.emailDe(login),
        password: motDePasse,
      );
    } on AuthException catch (e) {
      final m = e.message.toLowerCase();
      if (m.contains('invalid')) return 'Identifiant ou mot de passe incorrect';
      if (m.contains('confirm')) {
        return 'Ce compte n’est pas encore activé. Contactez l’administrateur.';
      }
      return e.message;
    } catch (e) {
      return 'Connexion impossible. Vérifiez votre réseau.';
    }

    final profil = await Api.monProfil();
    if (profil == null) {
      await Supabase.instance.client.auth.signOut();
      return 'Ce compte n’existe plus. Contactez l’administrateur.';
    }
    if (profil.fermeId != null) {
      final toutesFermes = await Api.fermes();
      final f = toutesFermes.cast<Ferme?>().firstWhere(
          (x) => x?.id == profil.fermeId,
          orElse: () => null);
      if (f != null && f.suspendue && profil.role != Role.admin) {
        await Supabase.instance.client.auth.signOut();
        return 'La ferme ${f.nom} est suspendue. Contactez l’administrateur.';
      }
    }
    moi = profil;
    notifyListeners();
    await rafraichir();
    return null;
  }

  Future<void> reprendreSession() async {
    if (Supabase.instance.client.auth.currentUser == null) return;
    Profil? profil;
    try {
      profil = await Api.monProfil().timeout(const Duration(seconds: 20));
    } catch (e) {
      // Pas de réseau au démarrage : on ne déconnecte pas. Déconnecter
      // ici obligerait à retaper son mot de passe dans une zone où le
      // réseau manque justement — exactement au mauvais moment.
      erreur = 'Pas de connexion. Réessayez quand le réseau revient.';
      notifyListeners();
      return;
    }
    if (profil == null) {
      await deconnexion();
      return;
    }
    moi = profil;
    notifyListeners();
    await rafraichir();
  }

  Future<void> deconnexion() async {
    await Supabase.instance.client.auth.signOut();
    // Les adresses signées d'une personne n'ont rien à faire en mémoire
    // quand une autre se connecte sur le même téléphone.
    LienFichier.oublier();
    moi = null;
    fermes = [];
    personnes = [];
    batiments = [];
    recettes = [];
    depenses = [];
    productions = [];
    depots = [];
    stocks = [];
    signalements = [];
    rapports = [];
    photos = [];
    clients = [];
    ventes = [];
    sorties = [];
    mortalites = [];
    vaccinations = [];
    stock = StockOeufs.vide;
    sortiesOeufs = [];
    carnet = [];
    versements = [];
    commandes = [];
    pointages = [];
    pointagesEnCours = [];
    monPointage = null;
    notifyListeners();
  }

  // ── Chargement ─────────────────────────────────────────────────────
  /// Le rafraîchissement en cours, s'il y en a un.
  ///
  /// Rien n'empêchait deux lectures de tourner en même temps — le
  /// bouton de la barre est désactivé pendant le chargement, mais pas le
  /// tirer-vers-le-bas. Le plus lent gagnait, et une saisie tout juste
  /// enregistrée disparaissait de la liste.
  Future<void>? _enCours;

  Future<void> rafraichir() {
    final dejaLa = _enCours;
    if (dejaLa != null) return dejaLa;
    final f = _rafraichir();
    _enCours = f;
    return f.whenComplete(() {
      if (_enCours == f) _enCours = null;
    });
  }

  Future<void> _rafraichir() async {
    if (moi == null) return;
    chargement = true;
    erreur = null;
    notifyListeners();

    final portee = estAdmin ? null : maFermeId;
    // Avant de lire les présences, on ferme celles dont le téléphone
    // s'est tu : sinon on afficherait comme « au travail » quelqu'un
    // dont l'application est éteinte depuis une heure.
    await fermerPointagesMuets();

    // Chaque lecture est isolée : si une table manque ou refuse l'accès,
    // elle revient vide et le reste de l'écran s'affiche quand même.
    // Avant, une seule requête en échec noircissait toute l'application.
    final manquants = <String>[];
    int tentees = 0, echouees = 0;

    // « actuel » est ce qui est déjà affiché. En cas d'échec réseau on le
    // garde : avant, un rafraîchissement raté vidait l'écran et le fermier
    // croyait ses saisies perdues.
    Future<T> lire<T>(String quoi, Future<T> Function() requete, T repli,
        {T? actuel}) async {
      tentees++;
      try {
        // Sans délai, une requête partie sur un réseau qui ne répond plus
        // laisse l'application tourner indéfiniment sur son sablier.
        return await requete().timeout(const Duration(seconds: 25));
      } catch (e) {
        echouees++;
        final t = e.toString();
        // « Table introuvable » veut dire qu'un fichier SQL n'a pas été
        // lancé : on le nomme, c'est réparable en une minute.
        if (t.contains('PGRST205') ||
            t.contains('PGRST202') ||
            t.contains('Could not find the function') ||
            t.contains('does not exist')) {
          manquants.add(quoi);
          // La table n'existe pas : garder l'ancien contenu induirait en
          // erreur, on rend bien le repli vide.
          return repli;
        }
        return actuel ?? repli;
      }
    }

    final resultats = await Future.wait<dynamic>([
      lire('fermes', Api.fermes, <Ferme>[], actuel: fermes),
      lire('profils', () => Api.profils(complet: estAdmin), <Profil>[],
          actuel: personnes),
      lire('bâtiments', () => Api.batiments(fermeId: portee), <Batiment>[],
          actuel: batiments),
      lire('recettes', () => Api.recettes(fermeId: portee), <Recette>[],
          actuel: recettes),
      lire('dépenses', () => Api.depenses(fermeId: portee), <Depense>[],
          actuel: depenses),
      lire('productions', () => Api.productions(fermeId: portee),
          <Production>[], actuel: productions),
      lire('dépôts', () => Api.depots(fermeId: portee), <Depot>[],
          actuel: depots),
      lire('stocks', () => Api.stocks(fermeId: portee), <Stock>[],
          actuel: stocks),
      lire('signalements', () => Api.signalements(fermeId: portee),
          <Signalement>[], actuel: signalements),
      lire('rapports', () => Api.rapports(fermeId: portee), <Rapport>[],
          actuel: rapports),
      lire('pointages', () => Api.pointages(fermeId: portee), <Pointage>[],
          actuel: pointages),
      lire('présences', Api.pointagesEnCours, <Pointage>[],
          actuel: pointagesEnCours),
      // Le pointage décide si le fermier peut saisir : une coupure réseau
      // ne doit surtout pas le faire passer pour hors ligne.
      lire('mon pointage', () => Api.pointageEnCours(moi!.id), null,
          actuel: monPointage),
      lire('photos', () => Api.photos(fermeId: portee), <Photo>[],
          actuel: photos),
      lire('clients', () => Api.clients(fermeId: portee), <Client>[],
          actuel: clients),
      lire('ventes', () => Api.ventes(fermeId: portee), <Vente>[],
          actuel: ventes),
      lire('mortalités', () => Api.mortalites(fermeId: portee), <Mortalite>[],
          actuel: mortalites),
      lire('vaccinations', () => Api.vaccinations(fermeId: portee),
          <Vaccination>[], actuel: vaccinations),
      lire('articles', Api.articlesPerso, <String, List<String>>{},
          actuel: articlesPerso),
      lire('mon profil', Api.monProfil, null, actuel: moi),
      lire('sorties de zone', () => Api.sorties(fermeId: portee),
          <SortieZone>[], actuel: sorties),
      // L'effectif vivant vient de la base, qui lit TOUTES les
      // déclarations de mortalité. Le téléphone n'en charge que les 500
      // dernières et croyait le cheptel plus grand qu'il n'est.
      lire('effectifs', () => Api.batimentsVivants(fermeId: portee),
          <String, Vivantes>{}, actuel: vivants),
      // Le stock d'alvéoles : ramassé moins vendu moins sorti, calculé
      // par la base à chaque lecture.
      lire('stock d’œufs', () => Api.stockOeufs(fermeId: portee),
          StockOeufs.vide, actuel: stock),
      lire('sorties d’œufs', () => Api.sortiesOeufs(fermeId: portee),
          <SortieOeufs>[], actuel: sortiesOeufs),
      lire('carnet', () => Api.carnet(fermeId: portee), <LigneCarnet>[],
          actuel: carnet),
      lire('versements', () => Api.versements(fermeId: portee), <Versement>[],
          actuel: versements),
      lire('commandes', () => Api.commandes(fermeId: portee), <Commande>[],
          actuel: commandes),
    ]);

    fermes = resultats[0] as List<Ferme>;
    personnes = resultats[1] as List<Profil>;
    batiments = resultats[2] as List<Batiment>;
    recettes = resultats[3] as List<Recette>;
    depenses = resultats[4] as List<Depense>;
    productions = resultats[5] as List<Production>;
    depots = resultats[6] as List<Depot>;
    stocks = resultats[7] as List<Stock>;
    signalements = resultats[8] as List<Signalement>;
    rapports = resultats[9] as List<Rapport>;
    pointages = resultats[10] as List<Pointage>;
    pointagesEnCours = resultats[11] as List<Pointage>;
    monPointage = resultats[12] as Pointage?;
    photos = resultats[13] as List<Photo>;
    clients = resultats[14] as List<Client>;
    ventes = resultats[15] as List<Vente>;
    mortalites = resultats[16] as List<Mortalite>;
    vaccinations = resultats[17] as List<Vaccination>;
    articlesPerso = resultats[18] as Map<String, List<String>>;
    final profilFrais = resultats[19] as Profil?;
    if (profilFrais != null) moi = profilFrais;
    sorties = resultats[20] as List<SortieZone>;
    vivants = resultats[21] as Map<String, Vivantes>;
    stock = resultats[22] as StockOeufs;
    sortiesOeufs = resultats[23] as List<SortieOeufs>;
    carnet = resultats[24] as List<LigneCarnet>;
    versements = resultats[25] as List<Versement>;
    commandes = resultats[26] as List<Commande>;

    // Tout est tombé : c'est le réseau, pas une table absente.
    if (echouees == tentees) {
      erreur = 'Pas de connexion. Les données affichées peuvent dater.';
    } else if (manquants.isNotEmpty) {
      // Le fermier lisait « la partie « effectifs » n'est pas encore
      // installée dans la base » : une phrase d'informaticien, et rien
      // qu'il puisse faire. On nomme ce qui manque et qui s'en occupe.
      erreur = manquants.length == 1
          ? 'La partie « ${manquants.first} » n’est pas encore en service. '
              'Tout le reste fonctionne ; votre administrateur le sait.'
          : '${manquants.length} parties ne sont pas encore en service '
              '(${manquants.join(', ')}). Tout le reste fonctionne ; '
              'votre administrateur le sait.';
    } else if (echouees > 0) {
      erreur = echouees == 1
          ? 'Une information n’a pas pu être chargée. '
              'Tirez vers le bas pour réessayer.'
          : '$echouees informations n’ont pas pu être chargées. '
              'Tirez vers le bas pour réessayer.';
    }

    chargement = false;
    tour++;
    notifyListeners();
  }

  static String _lisible(Object e) {
    final t = e.toString();
    // Le nom du serveur n'a même pas pu être résolu : la requête n'est
    // jamais partie, on peut réessayer sans risque de doublon.
    if (t.contains('Failed host lookup')) {
      return 'Pas de connexion internet. Rien n’a été envoyé, '
          'vous pouvez réessayer.';
    }
    // Coupure PENDANT l'envoi, ou délai dépassé : le serveur a peut-être
    // tout reçu. On ne dit jamais « échec » sans cet avertissement.
    if (e is TimeoutException ||
        t.contains('TimeoutException') ||
        t.contains('ClientException') ||
        t.contains('SocketException')) {
      return 'Le réseau a coupé pendant l’envoi. Regardez la liste avant '
          'de ressaisir : l’enregistrement est peut-être passé.';
    }
    if (t.contains('row-level security') || t.contains('violates')) {
      return 'Action refusée : vous n’avez pas le droit de faire cela.';
    }
    // Les refus écrits en français dans les fichiers SQL arrivaient à
    // l'éleveur noyés dans « PostgrestException(message: …, code: P0001,
    // details: …) ». On ne garde que la phrase.
    if (e is PostgrestException) {
      final code = e.code ?? '';
      if (code == 'PGRST202' || code == 'PGRST205') {
        return 'Cette partie n’est pas encore en service : l’installation '
            'doit être terminée.';
      }
      final m = e.message.trim();
      if (m.isNotEmpty) return m;
    }
    final i = t.indexOf('message: ');
    if (i >= 0) {
      final reste = t.substring(i + 9);
      final fin = reste.indexOf(', code:');
      return fin > 0 ? reste.substring(0, fin) : reste;
    }
    return t.replaceFirst('Exception: ', '');
  }

  /// Exécute une écriture puis recharge, en rendant l'erreur lisible.
  ///
  /// Les deux temps sont séparés exprès. Quand ils partageaient le même
  /// « try », un rechargement raté faisait passer une écriture réussie
  /// pour un échec : la personne recommençait et créait un doublon, ou
  /// se heurtait à « déjà utilisé » sans comprendre.
  Future<String?> agir(Future<void> Function() action) async {
    try {
      // Large, car une saisie peut emporter une vidéo. Mais borné : sans
      // cela, le bouton Enregistrer tourne sans fin et la personne finit
      // par ressaisir, créant un doublon.
      await action().timeout(const Duration(minutes: 3));
    } catch (e) {
      final message = _lisible(e);
      // Le délai n'annule pas l'envoi déjà parti : l'écriture est
      // peut-être passée. On recharge donc quand même, pour que la
      // personne VOIE si c'est enregistré au lieu de ressaisir et de
      // créer un doublon.
      try {
        await rafraichir();
      } catch (_) {}
      erreur = message;
      chargement = false;
      notifyListeners();
      return message;
    }

    try {
      await rafraichir();
    } catch (_) {
      erreur = 'C’est enregistré, mais la liste n’a pas pu être rechargée. '
          'Tirez vers le bas pour la rafraîchir.';
      chargement = false;
      notifyListeners();
    }
    return null;
  }

  // ── Pointage ───────────────────────────────────────────────────────
  /// Le fermier ne peut passer en ligne que depuis la ferme. La position
  /// est prise ici, mais c'est la base qui tranche.
  Future<String?> basculerPointage() async {
    if (moi == null) return 'Non connecté';
    if (moi!.suspendu) return 'Compte suspendu — action impossible.';

    final sortie = monPointage != null;
    Position2? pos;

    // Le fermier donne toujours sa position : soit elle est comparée au
    // repère de la ferme, soit — la première fois — c'est elle qui le
    // pose. Ne la demander que lorsque le repère existe déjà rendait ce
    // tout premier pointage impossible.
    final f = maFerme;
    if ((estFermier && f != null) ||
        (f?.latitude != null && f?.longitude != null)) {
      pos = await Localisation.position();
      // À l'arrivée, pas de position = pas de pointage pour un fermier.
      if (!sortie && estFermier && !pos.utilisable) {
        return pos.explication;
      }
    }

    final erreur = await agir(() async {
      if (sortie) {
        await Api.pointerSortie(
            latitude: pos?.latitude, longitude: pos?.longitude);
      } else {
        messagePointage = await Api.pointerArrivee(
            latitude: pos?.latitude,
            longitude: pos?.longitude,
            precision: pos?.precisionMetres);
      }
    });
    if (erreur != null) return erreur;

    // Le suivi continu ne tourne que pendant le pointage d'un fermier
    // sur une ferme dont la position est enregistrée. On relit la ferme
    // APRÈS l'enregistrement : si ce pointage vient de poser le repère,
    // la copie prise avant ne le porte pas, et le suivi ne démarrerait
    // pas le jour même — la base fermerait alors le pointage au bout de
    // 30 minutes en croyant le téléphone muet.
    final apres = maFerme;
    if (sortie) {
      await suivi.Presence.arreter();
    } else if (estFermier && apres?.latitude != null) {
      await suivi.Presence.demarrer(surSortie: (motif) async {
        await rafraichir();
        messageSortieAuto = motif;
        notifyListeners();
      });
    }
    return null;
  }

  /// Ce que la base a dit quand elle a mis quelqu'un hors ligne tout seul.
  /// L'écran le lit, l'affiche, puis le remet à null.
  String? messageSortieAuto;

  /// Ce que la base a répondu au pointage d'arrivée. Sert surtout le
  /// jour où ce pointage pose le repère de la ferme : la personne doit
  /// savoir que sa position vient de devenir la référence.
  String? messagePointage;

  /// Ferme les pointages dont le téléphone ne donne plus de nouvelles.
  /// Appelé au chargement par l'admin et le gérant : pas besoin de
  /// planificateur, ceux qui regardent font le ménage.
  Future<void> fermerPointagesMuets() async {
    if (!estAdmin && !estGerant) return;
    try {
      // Borné : ce ménage précède les 21 lectures. Sans délai, un réseau
      // qui accepte la connexion sans jamais répondre bloquait ici — et
      // le bouton de rafraîchissement étant désactivé pendant le
      // chargement, il ne restait qu'à tuer l'application.
      await Api.fermerPointagesMuets().timeout(const Duration(seconds: 15));
    } catch (_) {}
  }

  /// Vérifie que la personne est toujours sur place. Si elle a quitté la
  /// ferme, on la met hors ligne toute seule.
  /// Rend la distance en mètres, ou null si le contrôle ne s'applique pas.
  Future<double?> verifierPresence() async {
    if (moi == null || monPointage == null || !estFermier) return null;
    final f = maFerme;
    if (f?.latitude == null || f?.longitude == null) return null;

    final pos = await Localisation.position();
    if (!pos.utilisable) return null;

    final d = Localisation.distance(
        f!.latitude!, f.longitude!, pos.latitude!, pos.longitude!);

    if (d > f.rayonMetres) {
      await agir(() => Api.pointerSortie(
            latitude: pos.latitude,
            longitude: pos.longitude,
            auto: true,
          ));
    }
    return d;
  }

  // ── Aides de lecture ───────────────────────────────────────────────
  Ferme? ferme(String? id) => id == null
      ? null
      : fermes.cast<Ferme?>().firstWhere((f) => f?.id == id, orElse: () => null);

  Profil? personne(String? id) => id == null
      ? null
      : personnes.cast<Profil?>()
          .firstWhere((p) => p?.id == id, orElse: () => null);

  Batiment? batiment(String? id) => id == null
      ? null
      : batiments.cast<Batiment?>()
          .firstWhere((b) => b?.id == id, orElse: () => null);

  String nomFerme(String? id) => ferme(id)?.nom ?? '—';
  String nomPersonne(String? id) => personne(id)?.nomComplet ?? 'Utilisateur';

  List<Batiment> batimentsDe(String? fermeId) =>
      batiments.where((b) => b.fermeId == fermeId).toList();

  Client? clientDe(String? id) => id == null
      ? null
      : clients.cast<Client?>().firstWhere((c) => c?.id == id,
          orElse: () => null);

  String nomClient(String? id) => clientDe(id)?.nom ?? 'Client';

  // ── Le carnet ──────────────────────────────────────────────────────
  /// Ce qui reste dû sur une facture, versements déduits.
  ///
  /// Une facture marquée payée est soldée, quoi qu'il arrive : c'est
  /// la règle du carnet (sql/19), et l'écran doit dire la même chose
  /// que le carnet — sinon il pousse à un geste qui fausse tout.
  int resteDu(Vente v) {
    if (v.paye) return 0;
    final verse = versements
        .where((w) => w.venteId == v.id)
        .fold<int>(0, (s, w) => s + w.montant);
    final reste = v.montant - verse;
    return reste < 0 ? 0 : reste;
  }

  /// Tout l'argent que les clients doivent encore.
  int get totalDu => carnet.fold<int>(0, (s, l) => s + l.reste);

  /// Combien de clients ont une ardoise ouverte.
  int get clientsEndettes => carnet.where((l) => l.reste > 0).length;

  /// Les commandes qui attendent d'être livrées.
  List<Commande> get commandesEnAttente =>
      commandes.where((c) => c.attend).toList();

  /// Les alvéoles promises et pas encore livrées : à rapprocher du
  /// stock, sinon on vend deux fois les mêmes œufs.
  int get alveolesPromises =>
      commandesEnAttente.fold<int>(0, (s, c) => s + c.nbAlveoles);

  // ── Le cheptel vivant ──────────────────────────────────────────────
  /// Toutes les poules mortes depuis le comptage du fermier.
  ///
  /// Le chiffre vient de la base, qui lit toutes les déclarations. Le
  /// téléphone n'en charge que les 500 dernières : passé quelques mois
  /// il oubliait les plus anciennes, croyait le cheptel plus grand, et
  /// n'affichait pas la même chose au gérant et à l'administrateur.
  int mortsCumules(String batimentId) {
    final v = vivants[batimentId];
    if (v != null) return v.morts;
    // Le repli doit compter CE QUE COMPTE LA BASE, et pas autre chose :
    // les morts déclarées après la journée du comptage. Sinon le jour
    // où le fichier SQL est lancé, le cheptel « remonte » tout seul
    // sans que rien ne change dans le poulailler.
    final b = batiment(batimentId);
    final borne = b?.effectifPoseLe;
    return mortalites
        .where((m) =>
            m.batimentId == batimentId &&
            (borne == null ||
                (m.date != null && m.date!.isAfter(jourDe(borne)))))
        .fold<int>(0, (s, m) => s + m.nombre);
  }

  /// L'effectif réellement présent : le comptage moins les morts
  /// déclarées depuis. C'est lui qui doit servir au taux de ponte,
  /// jamais l'effectif de départ.
  int effectifVivant(Batiment b) {
    final v = vivants[b.id];
    if (v != null) return v.vivantes;
    final reste = b.nbPoules - mortsCumules(b.id);
    return reste < 0 ? 0 : reste;
  }

  /// Mortalité cumulée en % du comptage de départ.
  double tauxMortalite(Batiment b) =>
      b.nbPoules > 0 ? mortsCumules(b.id) / b.nbPoules * 100 : 0;

  int mortsDuJour(String batimentId, DateTime j) => mortalites
      .where((m) =>
          m.batimentId == batimentId && m.date != null && iso(m.date!) == iso(j))
      .fold<int>(0, (s, m) => s + m.nombre);

  /// Les morts des sept derniers jours — le signal qui compte vraiment.
  int mortsSemaine(String batimentId) {
    final depuis = aujourdhui().subtract(const Duration(days: 7));
    return mortalites
        .where((m) =>
            m.batimentId == batimentId &&
            m.date != null &&
            !m.date!.isBefore(depuis))
        .fold<int>(0, (s, m) => s + m.nombre);
  }

  Vaccination? vaccinFait(String batimentId, String vaccin, int ageJours) =>
      vaccinations.cast<Vaccination?>().firstWhere(
            (v) =>
                v!.batimentId == batimentId &&
                v.vaccin == vaccin &&
                v.ageJours == ageJours,
            orElse: () => null,
          );

  List<Profil> gerants() => personnes.where((p) => p.estGerant).toList();
  List<Profil> fermiers() => personnes.where((p) => p.estFermier).toList();
  List<Profil> fermiersDe(String fermeId) =>
      personnes.where((p) => p.estFermier && p.fermeId == fermeId).toList();

  // ── Ce que le gérant doit valider (saisies des fermiers) ───────────
  int get aValiderGerant => estGerant
      ? recettes.where((r) => r.statut == Statut.attenteGerant).length +
          depenses.where((d) => d.statut == Statut.attenteGerant).length +
          productions.where((p) => p.statut == Statut.attenteGerant).length +
          depots.where((d) => d.statut == Statut.attenteGerant).length
      : 0;

  // ── Ce que l'admin doit valider (saisies des gérants) ──────────────
  int get aValiderAdmin => estAdmin
      ? recettes.where((r) => r.statut == Statut.attenteAdmin).length +
          depenses.where((d) => d.statut == Statut.attenteAdmin).length +
          productions.where((p) => p.statut == Statut.attenteAdmin).length +
          depots.where((d) => d.statut == Statut.attenteAdmin).length
      : 0;

  int get aValider => estAdmin ? aValiderAdmin : aValiderGerant;

  /// Le statut qu'attend une saisie pour être validée par moi.
  String get statutAValider =>
      estAdmin ? Statut.attenteAdmin : Statut.attenteGerant;

  // ── Chiffres ───────────────────────────────────────────────────────
  int totalRecettes({String? fermeId, DateTime? mois}) => recettes
      .where((r) =>
          r.statut == Statut.valide &&
          (fermeId == null || r.fermeId == fermeId) &&
          _memeMois(r.date, mois))
      .fold<int>(0, (s, r) => s + r.montant);

  int totalDepenses({String? fermeId, DateTime? mois, String? categorie}) =>
      depenses
          .where((d) =>
              d.statut == Statut.valide &&
              (fermeId == null || d.fermeId == fermeId) &&
              (categorie == null || d.categorie == categorie) &&
              _memeMois(d.date, mois))
          .fold<int>(0, (s, d) => s + d.montant);

  /// Les dépôts que l'administration a envoyés à la ferme.
  int totalDepotsRecus({String? fermeId, DateTime? mois}) => depots
      .where((d) =>
          d.statut == Statut.valide &&
          d.roleAuteur == Role.admin &&
          (fermeId == null || d.fermeId == fermeId) &&
          _memeMois(d.date, mois))
      .fold<int>(0, (s, d) => s + d.montant);

  /// Les dépôts que la ferme a fait remonter à l'administration.
  int totalDepotsEnvoyes({String? fermeId}) => depots
      .where((d) =>
          d.statut == Statut.valide &&
          d.roleAuteur != Role.admin &&
          (fermeId == null || d.fermeId == fermeId))
      .fold<int>(0, (s, d) => s + d.montant);

  int solde({String? fermeId}) =>
      totalRecettes(fermeId: fermeId) +
      totalDepotsRecus(fermeId: fermeId) -
      totalDepenses(fermeId: fermeId);

  int oeufsDuJour({String? fermeId, DateTime? date}) {
    final j = date ?? aujourdhui();
    return productions
        .where((p) =>
            p.statut == Statut.valide &&
            (fermeId == null || p.fermeId == fermeId) &&
            p.date != null &&
            iso(p.date!) == iso(j))
        .fold<int>(0, (s, p) => s + p.oeufs);
  }

  static bool _memeMois(DateTime? d, DateTime? mois) {
    if (mois == null) return true;
    if (d == null) return false;
    return d.year == mois.year && d.month == mois.month;
  }

  /// Les 7 derniers jours de production, pour la courbe du tableau de bord.
  List<({DateTime jour, int oeufs, int valeur})> serieProduction(
      {String? fermeId, int jours = 7}) {
    final base = aujourdhui();
    return List.generate(jours, (i) {
      final j = base.subtract(Duration(days: jours - 1 - i));
      final lot = productions.where((p) =>
          p.statut == Statut.valide &&
          (fermeId == null || p.fermeId == fermeId) &&
          p.date != null &&
          iso(p.date!) == iso(j));
      return (
        jour: j,
        oeufs: lot.fold<int>(0, (s, p) => s + p.oeufs),
        valeur: lot.fold<int>(0, (s, p) => s + p.valeur),
      );
    });
  }

  /// Recettes et dépenses des 6 derniers mois.
  List<({DateTime mois, int recettes, int depenses})> serieMensuelle(
      {String? fermeId, int mois = 6}) {
    final n = DateTime.now();
    return List.generate(mois, (i) {
      final m = DateTime(n.year, n.month - (mois - 1 - i));
      return (
        mois: m,
        recettes: totalRecettes(fermeId: fermeId, mois: m),
        depenses: totalDepenses(fermeId: fermeId, mois: m),
      );
    });
  }
}
