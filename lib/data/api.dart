import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/comparaison.dart';
import '../core/constantes.dart';
import '../core/format.dart';
import '../models/modeles.dart';

/// Pourquoi un calcul demandé à la base n'a pas répondu.
///
/// Un `catch` nu accusait le réseau dans tous les cas. Tant qu'un
/// fichier SQL n'était pas lancé, les trois rôles lisaient « la
/// connexion a coupé » pour toujours, avec un réseau parfait, et
/// personne ne pouvait deviner qu'il manquait une installation.
enum Panne { reseau, pasEnService, refuse }

Panne panneDe(Object e) {
  final t = e.toString();
  if (t.contains('PGRST202') ||
      t.contains('PGRST205') ||
      t.contains('Could not find the function') ||
      t.contains('does not exist')) {
    return Panne.pasEnService;
  }
  if (t.contains('42501') ||
      t.contains('permission denied') ||
      t.contains('row-level security')) {
    return Panne.refuse;
  }
  return Panne.reseau;
}

String direPanne(Panne p) => switch (p) {
      Panne.pasEnService =>
        'Le calcul du pourcentage n’est pas encore en service. '
            'Votre administrateur doit terminer l’installation.',
      Panne.refuse => 'Vous n’avez pas accès à ces chiffres.',
      Panne.reseau => 'Les pourcentages n’ont pas pu être calculés : '
          'la connexion a coupé. Tirez vers le bas pour réessayer.',
    };

/// Une photo ou un document choisi par l'utilisateur, gardé sous forme
/// d'octets : c'est la seule forme qui marche à la fois sur le téléphone
/// et dans un navigateur, où les fichiers n'ont pas de chemin sur disque.
class FichierChoisi {
  final Uint8List octets;
  final String nom;

  const FichierChoisi(this.octets, this.nom);

  String get extension {
    final point = nom.lastIndexOf('.');
    if (point < 0 || point == nom.length - 1) return 'bin';
    return nom.substring(point + 1).toLowerCase();
  }

  /// Sans ce type, le navigateur télécharge le fichier au lieu de le
  /// montrer, et une vidéo refuse de se lire.
  String get typeMime => switch (extension) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'webp' => 'image/webp',
        'heic' => 'image/heic',
        'pdf' => 'application/pdf',
        'mp4' => 'video/mp4',
        'mov' => 'video/quicktime',
        '3gp' => 'video/3gpp',
        'webm' => 'video/webm',
        'mkv' => 'video/x-matroska',
        'avi' => 'video/x-msvideo',
        _ => 'application/octet-stream',
      };
}

/// Tout ce que l'application demande à la base passe par ici.
class Api {
  static SupabaseClient get _db => Supabase.instance.client;

  // ── FERMES ─────────────────────────────────────────────────────────
  static Future<List<Ferme>> fermes() async {
    final r = await _db.from('fermes').select().order('nom');
    return r.map<Ferme>((m) => Ferme.depuis(m)).toList();
  }

  static Future<void> creerFerme({
    required String nom,
    String adresse = '',
    String ville = '',
    String notes = '',
    int prixAlveole = prixAlveoleDefaut,
  }) =>
      _db.from('fermes').insert({
        'nom': nom,
        'adresse': adresse,
        'ville': ville,
        'notes': notes,
        'prix_alveole': prixAlveole,
        'statut': 'Actif',
      });

  static Future<void> majFerme(String id, Map<String, dynamic> champs) =>
      _db.from('fermes').update(champs).eq('id', id);

  static Future<void> supprimerFerme(String id) =>
      _db.from('fermes').delete().eq('id', id);

  /// Le prix de l'alvéole se change sur la ferme ET sur ses bâtiments,
  /// sinon les bâtiments continuent de calculer avec l'ancien prix.
  static Future<void> changerPrixAlveole(String fermeId, int prix) async {
    await _db.from('fermes').update({'prix_alveole': prix}).eq('id', fermeId);
    await _db
        .from('batiments')
        .update({'prix_alveole': prix}).eq('ferme_id', fermeId);
  }

  // ── PROFILS ────────────────────────────────────────────────────────
  /// L'admin voit les fiches complètes ; les autres ne voient de leurs
  /// collègues que le nom, le rôle et le téléphone — pas le salaire.
  static Future<List<Profil>> profils({required bool complet}) async {
    final r = await _db
        .from(complet ? 'profils' : 'collegues')
        .select()
        .order('nom');
    return r.map<Profil>((m) => Profil.depuis(m)).toList();
  }

  static Future<Profil?> monProfil() async {
    final id = _db.auth.currentUser?.id;
    if (id == null) return null;
    final r = await _db.from('profils').select().eq('id', id).maybeSingle();
    return r == null ? null : Profil.depuis(r);
  }

  /// Crée le compte de connexion PUIS sa fiche.
  ///
  /// C'est la base qui crée le compte, déjà confirmé, et la fiche dans
  /// le même mouvement : soit les deux existent, soit aucun des deux.
  ///
  /// Avant, l'application passait par la porte d'inscription publique.
  /// Supabase envoyait alors un courriel de confirmation à une adresse
  /// qui n'existe pas (12345678@idiamaa.com) : le compte était créé
  /// mais verrouillé pour toujours — « création réussie, connexion
  /// impossible ». Voir sql/12_idiama_securite.sql.
  static Future<void> creerUtilisateur({
    required String login,
    required String motDePasse,
    required String nom,
    required String prenom,
    required String role,
    String? fermeId,
    Map<String, dynamic> autresChamps = const {},
  }) async {
    await _db.rpc('admin_creer_utilisateur', params: {
      'p_login': login.trim().toLowerCase(),
      'p_mot_de_passe': motDePasse,
      'p_role': role,
      'p_ferme': fermeId,
      'p_champs': {'nom': nom, 'prenom': prenom, ...autresChamps},
    });
  }

  static Future<void> majProfil(String id, Map<String, dynamic> champs) =>
      _db.from('profils').update(champs).eq('id', id);

  /// Efface la fiche ET le compte de connexion. Avant, seule la fiche
  /// partait : le compte survivait sans fiche, donc avec le rôle
  /// « aucun » — celui qui passait à travers les serrures.
  static Future<void> supprimerProfil(String id) =>
      _db.rpc('admin_supprimer_utilisateur', params: {'p_profil': id});

  static Future<void> changerMotDePasse(String nouveau) =>
      _db.auth.updateUser(UserAttributes(password: nouveau));

  /// L'administrateur redonne un mot de passe à quelqu'un qui a perdu le
  /// sien. La base vérifie elle-même que l'appelant est bien admin :
  /// l'application ne détient aucun pouvoir spécial.
  static Future<String> adminChangerMotDePasse(
      String profilId, String nouveau) async {
    final r = await _db.rpc('admin_changer_mot_de_passe', params: {
      'p_profil': profilId,
      'p_nouveau': nouveau,
    });
    return '$r';
  }

  /// Change l'identifiant de connexion. Il sert aussi d'adresse interne,
  /// donc la base le met à jour aux trois endroits d'un seul coup.
  static Future<String> adminChangerIdentifiant(
      String profilId, String nouveau) async {
    final r = await _db.rpc('admin_changer_identifiant', params: {
      'p_profil': profilId,
      'p_nouveau': nouveau,
    });
    return '$r';
  }

  /// Tire un numéro d'accès à 8 chiffres encore libre. C'est la base
  /// qui vérifie l'unicité : deux admins qui créent en même temps ne
  /// peuvent pas tomber sur le même.
  static Future<String> nouveauNumeroAcces() async {
    final r = await _db.rpc('nouveau_numero_acces');
    return '$r';
  }

  /// Attribue un gérant et des fermiers à une ferme, en une passe.
  static Future<void> attribuer({
    required String fermeId,
    required String? gerantId,
    required List<String> fermierIds,
  }) async {
    // On détache d'abord tout le monde de cette ferme…
    await _db
        .from('profils')
        .update({'ferme_id': null})
        .eq('ferme_id', fermeId)
        .neq('role', 'admin');
    // … puis on rattache ceux qui ont été cochés.
    if (gerantId != null) {
      await _db.from('profils').update({'ferme_id': fermeId}).eq('id', gerantId);
    }
    for (final f in fermierIds) {
      await _db.from('profils').update({'ferme_id': fermeId}).eq('id', f);
    }
    await _db.from('fermes').update({'gerant_id': gerantId}).eq('id', fermeId);
  }

  // ── BÂTIMENTS ──────────────────────────────────────────────────────
  static Future<List<Batiment>> batiments({String? fermeId}) async {
    var q = _db.from('batiments').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('nom');
    return r.map<Batiment>((m) => Batiment.depuis(m)).toList();
  }

  static Future<void> creerBatiment(Map<String, dynamic> champs) =>
      _db.from('batiments').insert(champs);

  static Future<void> majBatiment(String id, Map<String, dynamic> champs) =>
      _db.from('batiments').update(champs).eq('id', id);

  static Future<void> supprimerBatiment(String id) =>
      _db.from('batiments').delete().eq('id', id);

  // ── RECETTES ───────────────────────────────────────────────────────
  static Future<List<Recette>> recettes({String? fermeId}) async {
    var q = _db.from('recettes').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('date', ascending: false);
    return r.map<Recette>((m) => Recette.depuis(m)).toList();
  }

  static Future<void> creerRecette(Map<String, dynamic> champs) =>
      _db.from('recettes').insert(champs);

  static Future<void> supprimerRecette(String id) =>
      _db.from('recettes').delete().eq('id', id);

  // ── DÉPENSES ───────────────────────────────────────────────────────
  static Future<List<Depense>> depenses({String? fermeId}) async {
    var q = _db.from('depenses').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('date', ascending: false);
    return r.map<Depense>((m) => Depense.depuis(m)).toList();
  }

  static Future<void> creerDepense(Map<String, dynamic> champs) =>
      _db.from('depenses').insert(champs);

  static Future<void> supprimerDepense(String id) =>
      _db.from('depenses').delete().eq('id', id);

  // ── PRODUCTIONS (alvéoles) ─────────────────────────────────────────
  static Future<List<Production>> productions({String? fermeId}) async {
    var q = _db.from('productions').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('date', ascending: false);
    return r.map<Production>((m) => Production.depuis(m)).toList();
  }

  /// Une seule ligne par bâtiment et par jour : resaisir le même jour
  /// corrige la valeur au lieu d'en ajouter une, et le gérant qui repasse
  /// derrière son fermier remplace la saisie sans la dédoubler.
  static Future<void> enregistrerProduction({
    required String fermeId,
    required String batimentId,
    required String auteurId,
    required String roleAuteur,
    required DateTime date,
    required int nbAlveoles,
    required int prixAlveole,
  }) =>
      _db.from('productions').upsert({
        'ferme_id': fermeId,
        'batiment_id': batimentId,
        'auteur_id': auteurId,
        'role_auteur': roleAuteur,
        'date': iso(date),
        'nb_alveoles': nbAlveoles,
        'oeufs': nbAlveoles * oeufsParAlveole,
        'valeur': nbAlveoles * prixAlveole,
        'statut': Statut.aLaCreation(roleAuteur),
        'motif_rejet': '',
      }, onConflict: 'batiment_id,date');

  static Future<void> supprimerProduction(String id) =>
      _db.from('productions').delete().eq('id', id);

  // ── DÉPÔTS ─────────────────────────────────────────────────────────
  static Future<List<Depot>> depots({String? fermeId}) async {
    var q = _db.from('depots').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('date', ascending: false);
    return r.map<Depot>((m) => Depot.depuis(m)).toList();
  }

  static Future<void> creerDepot(Map<String, dynamic> champs) =>
      _db.from('depots').insert(champs);

  static Future<void> supprimerDepot(String id) =>
      _db.from('depots').delete().eq('id', id);

  // ── VALIDATION (commun à recettes, dépenses, productions, dépôts) ──
  /// Chaque saisie n'est validée que par l'échelon juste au-dessus :
  /// celle d'un fermier par son gérant, celle d'un gérant par l'admin.
  /// Une fois validée, elle compte dans les totaux — nulle part ailleurs.
  static Future<void> valider(String table, List<String> ids,
      {required String roleValidateur}) async {
    if (ids.isEmpty) return;
    await _db.from(table).update(
        {'statut': Statut.valide, 'motif_rejet': ''}).inFilter('id', ids);
  }

  static Future<void> rejeter(String table, List<String> ids, String motif) async {
    if (ids.isEmpty) return;
    await _db.from(table).update({
      'statut': Statut.rejete,
      'motif_rejet': motif,
    }).inFilter('id', ids);
  }

  // ── POINTAGE ───────────────────────────────────────────────────────
  static Future<Pointage?> pointageEnCours(String profilId) async {
    final r = await _db
        .from('pointages')
        .select()
        .eq('profil_id', profilId)
        .eq('statut', 'en_cours')
        .order('debut', ascending: false)
        .limit(1)
        .maybeSingle();
    return r == null ? null : Pointage.depuis(r);
  }

  static Future<List<Pointage>> pointages({
    String? profilId,
    String? fermeId,
    int limite = 200,
  }) async {
    var q = _db.from('pointages').select();
    if (profilId != null) q = q.eq('profil_id', profilId);
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('debut', ascending: false).limit(limite);
    return r.map<Pointage>((m) => Pointage.depuis(m)).toList();
  }

  static Future<List<Pointage>> pointagesEnCours() async {
    final r = await _db
        .from('pointages')
        .select()
        .eq('statut', 'en_cours')
        .order('debut', ascending: false);
    return r.map<Pointage>((m) => Pointage.depuis(m)).toList();
  }

  /// C'est la base qui décide si le pointage est accepté : elle vérifie
  /// la distance à la ferme. Un téléphone modifié qui appellerait l'API
  /// directement se ferait refuser de la même façon.
  /// Rend le message de la base. Le jour où ce pointage pose le repère
  /// de la ferme, elle le dit — et la personne doit le lire.
  static Future<String?> pointerArrivee(
      {double? latitude, double? longitude, double? precision}) async {
    final r = await _db.rpc('pointer_arrivee', params: {
      'p_latitude': latitude,
      'p_longitude': longitude,
      'p_precision': precision,
    });
    if (r is! List || r.isEmpty) return null;
    final m = '${(r.first as Map)['message'] ?? ''}';
    return m.isEmpty ? null : m;
  }

  /// Ferme les pointages dont le telephone ne donne plus signe de vie.
  static Future<void> fermerPointagesMuets({int minutes = 30}) async {
    await _db.rpc('fermer_pointages_silencieux', params: {'p_minutes': minutes});
  }

  static Future<void> pointerSortie(
      {double? latitude, double? longitude, bool auto = false}) async {
    await _db.rpc('pointer_sortie', params: {
      'p_latitude': latitude,
      'p_longitude': longitude,
      'p_auto': auto,
    });
  }

  /// L'administrateur dit « j'ai regardé, le repère est au bon endroit ».
  /// Cela ne déplace rien : pour corriger, on repasse par la fiche.
  static Future<void> confirmerPosition(String fermeId) =>
      _db.rpc('admin_confirmer_position', params: {'p_ferme': fermeId});

  // ── LECTURES BORNÉES PAR UNE PÉRIODE (le relevé de compte) ─────────
  //
  // Les listes de l'écran sont plafonnées par le serveur : 200 pointages,
  // 500 ventes… Un relevé trimestriel ou annuel fabriqué à partir
  // d'elles serait silencieusement incomplet — « 8 jours pointés » pour
  // une année. Le relevé relit donc la base, bornée par ses dates.
  //
  // `debut` est inclus, `fin` exclu : on passe le premier jour de la
  // période suivante, ce qui évite d'oublier le dernier jour.

  static Future<List<Recette>> recettesEntre(
      {String? fermeId, required DateTime debut, required DateTime fin}) async {
    var q = _db.from('recettes').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.gte('date', iso(debut)).lt('date', iso(fin)).limit(20000);
    return r.map<Recette>((m) => Recette.depuis(m)).toList();
  }

  static Future<List<Depense>> depensesEntre(
      {String? fermeId, required DateTime debut, required DateTime fin}) async {
    var q = _db.from('depenses').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.gte('date', iso(debut)).lt('date', iso(fin)).limit(20000);
    return r.map<Depense>((m) => Depense.depuis(m)).toList();
  }

  static Future<List<Depot>> depotsEntre(
      {String? fermeId, required DateTime debut, required DateTime fin}) async {
    var q = _db.from('depots').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.gte('date', iso(debut)).lt('date', iso(fin)).limit(20000);
    return r.map<Depot>((m) => Depot.depuis(m)).toList();
  }

  static Future<List<Production>> productionsEntre(
      {String? fermeId, required DateTime debut, required DateTime fin}) async {
    var q = _db.from('productions').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.gte('date', iso(debut)).lt('date', iso(fin)).limit(20000);
    return r.map<Production>((m) => Production.depuis(m)).toList();
  }

  static Future<List<Vente>> ventesEntre(
      {String? fermeId, required DateTime debut, required DateTime fin}) async {
    var q = _db.from('ventes').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.gte('date', iso(debut)).lt('date', iso(fin)).limit(20000);
    return r.map<Vente>((m) => Vente.depuis(m)).toList();
  }

  static Future<List<Mortalite>> mortalitesEntre(
      {String? fermeId, required DateTime debut, required DateTime fin}) async {
    var q = _db.from('mortalites').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.gte('date', iso(debut)).lt('date', iso(fin)).limit(20000);
    return r.map<Mortalite>((m) => Mortalite.depuis(m)).toList();
  }

  // Les pointages et les sorties portent un instant, pas une date : on
  // compare donc en temps universel, sinon le fuseau ferait basculer le
  // premier et le dernier jour dans la mauvaise période.
  static Future<List<Pointage>> pointagesEntre(
      {String? fermeId, required DateTime debut, required DateTime fin}) async {
    var q = _db.from('pointages').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q
        .gte('debut', debut.toUtc().toIso8601String())
        .lt('debut', fin.toUtc().toIso8601String())
        .limit(20000);
    return r.map<Pointage>((m) => Pointage.depuis(m)).toList();
  }

  static Future<List<SortieZone>> sortiesEntre(
      {String? fermeId, required DateTime debut, required DateTime fin}) async {
    var q = _db.from('sorties_zone').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q
        .gte('moment', debut.toUtc().toIso8601String())
        .lt('moment', fin.toUtc().toIso8601String())
        .limit(20000);
    return r.map<SortieZone>((m) => SortieZone.depuis(m)).toList();
  }

  /// Ce qui était validé AVANT la période : le solde d'ouverture. Sans
  /// lui, deux relevés de deux mois consécutifs ne se raccordent pas.
  static Future<List<Recette>> recettesAvant(
      {String? fermeId, required DateTime fin}) async {
    var q = _db.from('recettes').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.lt('date', iso(fin)).eq('statut', Statut.valide).limit(20000);
    return r.map<Recette>((m) => Recette.depuis(m)).toList();
  }

  static Future<List<Depense>> depensesAvant(
      {String? fermeId, required DateTime fin}) async {
    var q = _db.from('depenses').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.lt('date', iso(fin)).eq('statut', Statut.valide).limit(20000);
    return r.map<Depense>((m) => Depense.depuis(m)).toList();
  }

  static Future<List<Depot>> depotsAvant(
      {String? fermeId, required DateTime fin}) async {
    var q = _db.from('depots').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.lt('date', iso(fin)).eq('statut', Statut.valide).limit(20000);
    return r.map<Depot>((m) => Depot.depuis(m)).toList();
  }

  /// Le pourcentage de ponte des six periodes, calcule par la base.
  /// Le telephone ne sait pas le faire : il ne connait qu une partie
  /// des mortalites et des productions. Voir sql/17.
  static Future<PonteComparee> ponteComparee(
      {String? batimentId, String? fermeId}) async {
    final r = await _db.rpc('ponte_comparee', params: {
      'p_batiment': batimentId,
      'p_ferme': fermeId,
    });
    if (r is! List) return PonteComparee.vide;
    return PonteComparee.depuis(r);
  }

  /// Toutes les periodes de TOUS les batiments, en un seul appel.
  /// L ecran Sante en demandait un par batiment : dix batiments, dix
  /// allers-retours sur un reseau guineen. Voir sql/17.
  static Future<Map<String, PonteComparee>> ponteCompareeParBatiment(
      {String? fermeId}) async {
    final r = await _db.rpc('ponte_comparee_par_batiment', params: {
      'p_ferme': fermeId,
    });
    final brut = <String, Map<String, Ponte>>{};
    if (r is! List) return {};
    for (final l in r) {
      final m = l as Map<String, dynamic>;
      final id = m['batiment_id'];
      if (id == null) continue;
      (brut['$id'] ??= {})['${m['periode']}'] = Ponte.depuis(m);
    }
    return {
      for (final e in brut.entries)
        e.key: PonteComparee.parPeriode(e.value),
    };
  }

  /// Le pourcentage de ponte sur une periode choisie (les 30 derniers
  /// jours, les 7, l annee). [fin] est EXCLUE.
  static Future<Ponte> ponteEntre(
      {required DateTime debut,
      required DateTime fin,
      String? batimentId,
      String? fermeId}) async {
    final r = await _db.rpc('ponte_entre', params: {
      'p_debut': iso(debut),
      'p_fin': iso(fin),
      'p_batiment': batimentId,
      'p_ferme': fermeId,
    });
    if (r is! List || r.isEmpty) return Ponte.vide;
    return Ponte.depuis(r.first as Map<String, dynamic>);
  }

  /// Le taux de chaque batiment sur la periode, pour le classement.
  /// Un batiment sans aucune saisie est ABSENT de la reponse : il n a
  /// pas un taux de zero, il n a pas de taux.
  static Future<Map<String, Ponte>> pontePourBatiments(
      {required DateTime debut,
      required DateTime fin,
      String? fermeId}) async {
    final r = await _db.rpc('ponte_par_batiment', params: {
      'p_debut': iso(debut),
      'p_fin': iso(fin),
      'p_ferme': fermeId,
    });
    final par = <String, Ponte>{};
    if (r is! List) return par;
    for (final l in r) {
      final m = l as Map<String, dynamic>;
      final id = m['batiment_id'];
      if (id != null) par['$id'] = Ponte.depuis(m);
    }
    return par;
  }

  /// L effectif vivant de chaque batiment, calcule par la base. Le
  /// telephone le deduisait d une liste de morts plafonnee a 500 : il
  /// croyait le cheptel plus grand qu il n est. Voir sql/17.
  static Future<Map<String, Vivantes>> batimentsVivants(
      {String? fermeId}) async {
    var q = _db.from('batiments_vivants').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q;
    final par = <String, Vivantes>{};
    for (final m in r) {
      final id = m['id'];
      if (id != null) {
        par['$id'] = Vivantes(
          vivantes: (m['vivantes'] as num?)?.toInt() ?? 0,
          morts: (m['morts'] as num?)?.toInt() ?? 0,
        );
      }
    }
    return par;
  }

  /// Le fermier pose le nombre de poulets, une seule fois. Ensuite,
  /// c'est la declaration des morts qui fait baisser l'effectif vivant.
  static Future<void> poserEffectif(String batimentId, int nombre) =>
      _db.rpc('poser_effectif',
          params: {'p_batiment': batimentId, 'p_nombre': nombre});

  static Future<void> confirmerEffectif(String batimentId) =>
      _db.rpc('admin_confirmer_effectif', params: {'p_batiment': batimentId});

  /// Le gerant ou l administrateur corrige une faute de frappe. La date
  /// du comptage n est PAS deplacee : les morts deja declarees restent
  /// deduites et les pourcentages des jours passes ne changent pas.
  static Future<void> corrigerEffectif(String batimentId, int nombre) =>
      _db.rpc('corriger_effectif',
          params: {'p_batiment': batimentId, 'p_nombre': nombre});

  // ── SORTIES DE ZONE ET ITINÉRAIRE ──────────────────────────────────
  /// Les fois où quelqu'un a quitté sa ferme pendant qu'il était en
  /// ligne. C'est la base qui les écrit, pendant le suivi.
  static Future<List<SortieZone>> sorties({String? fermeId}) async {
    var q = _db.from('sorties_zone').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('moment', ascending: false).limit(200);
    return r.map<SortieZone>((m) => SortieZone.depuis(m)).toList();
  }

  /// Le chemin parcouru pendant un pointage, du plus ancien au plus
  /// récent. Le suivi s'arrête deux heures après la sortie.
  static Future<List<Trajet>> trajets(String pointageId) async {
    // Du plus RÉCENT au plus ancien avant la limite : sur une longue
    // journée, ce sont les points d'après la sortie qui comptent, et
    // l'ordre inverse les aurait coupés.
    final r = await _db
        .from('trajets')
        .select()
        .eq('pointage_id', pointageId)
        .order('moment', ascending: false)
        .limit(500);
    return r.map<Trajet>((m) => Trajet.depuis(m)).toList().reversed.toList();
  }

  /// L'administrateur a vu la sortie : elle ne clignote plus.
  static Future<void> marquerSortieVue(String id) => _db
      .from('sorties_zone')
      .update({'vu_par_admin': true}).eq('id', id);

  // ── STOCKS ─────────────────────────────────────────────────────────
  static Future<List<Stock>> stocks({String? fermeId}) async {
    var q = _db.from('stocks').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('nom');
    return r.map<Stock>((m) => Stock.depuis(m)).toList();
  }

  static Future<void> creerStock(Map<String, dynamic> champs) =>
      _db.from('stocks').insert(champs);

  static Future<void> majStock(String id, Map<String, dynamic> champs) =>
      _db.from('stocks').update(champs).eq('id', id);

  static Future<void> supprimerStock(String id) =>
      _db.from('stocks').delete().eq('id', id);

  /// La base fait le calcul et refuse une sortie plus grosse que le stock.
  static Future<double> bougerStock({
    required String stockId,
    required bool entree,
    required double quantite,
    String note = '',
  }) async {
    final r = await _db.rpc('bouger_stock', params: {
      'p_stock': stockId,
      'p_type': entree ? 'entree' : 'sortie',
      'p_qte': quantite,
      'p_note': note,
    });
    return double.tryParse('$r') ?? 0;
  }

  static Future<List<MouvementStock>> mouvements(String stockId) async {
    final r = await _db
        .from('mouvements_stock')
        .select()
        .eq('stock_id', stockId)
        .order('cree_le', ascending: false)
        .limit(50);
    return r.map<MouvementStock>((m) => MouvementStock.depuis(m)).toList();
  }

  // ── SIGNALEMENTS ───────────────────────────────────────────────────
  static Future<List<Signalement>> signalements({String? fermeId}) async {
    var q = _db.from('signalements').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('date', ascending: false);
    return r.map<Signalement>((m) => Signalement.depuis(m)).toList();
  }

  static Future<void> creerSignalement(Map<String, dynamic> champs) =>
      _db.from('signalements').insert(champs);

  static Future<void> majSignalement(String id, Map<String, dynamic> champs) =>
      _db.from('signalements').update(champs).eq('id', id);

  // ── RAPPORTS ───────────────────────────────────────────────────────
  static Future<List<Rapport>> rapports({String? fermeId}) async {
    var q = _db.from('rapports').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('date', ascending: false);
    return r.map<Rapport>((m) => Rapport.depuis(m)).toList();
  }

  static Future<void> creerRapport(Map<String, dynamic> champs) =>
      _db.from('rapports').insert(champs);

  static Future<void> supprimerRapport(String id) =>
      _db.from('rapports').delete().eq('id', id);

  // ── CLIENTS REVENDEURS ET VENTES ───────────────────────────────────
  static Future<List<Client>> clients({String? fermeId}) async {
    var q = _db.from('clients').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('nom');
    return r.map<Client>((m) => Client.depuis(m)).toList();
  }

  static Future<void> creerClient(Map<String, dynamic> champs) =>
      _db.from('clients').insert(champs);

  static Future<void> majClient(String id, Map<String, dynamic> champs) =>
      _db.from('clients').update(champs).eq('id', id);

  static Future<void> supprimerClient(String id) =>
      _db.from('clients').delete().eq('id', id);

  static Future<List<Vente>> ventes({String? fermeId}) async {
    var q = _db.from('ventes').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('date', ascending: false).limit(500);
    return r.map<Vente>((m) => Vente.depuis(m)).toList();
  }

  /// La vente et la recette qui va avec sont créées ensemble par la base :
  /// impossible d'avoir une facture sans l'argent dans les comptes.
  /// Rend le numéro de facture.
  static Future<String> enregistrerVente({
    required String clientId,
    required DateTime date,
    required int nbAlveoles,
    required int prixAlveole,
    required bool paye,
    String note = '',
  }) async {
    final r = await _db.rpc('enregistrer_vente', params: {
      'p_client': clientId,
      'p_date': iso(date),
      'p_nb_alveoles': nbAlveoles,
      'p_prix_alveole': prixAlveole,
      'p_paye': paye,
      'p_note': note,
    });
    if (r is List && r.isNotEmpty) return '${r.first['reference']}';
    return '';
  }

  static Future<void> supprimerVente(String id) =>
      _db.rpc('supprimer_vente', params: {'p_vente': id});

  static Future<void> majVente(String id, Map<String, dynamic> champs) =>
      _db.from('ventes').update(champs).eq('id', id);

  /// Encaisser une facture : cela INSCRIT un versement du reste du,
  /// rattache a la facture. On n ecrit plus jamais `paye` a la main —
  /// c etait une seconde verite a cote des versements, et un client
  /// ayant solde son ardoise voyait sa facture suivante effacee par
  /// une avance fantome. Voir sql/19. Rend le montant encaisse.
  static Future<int> encaisserFacture(String venteId,
      {String moyen = 'especes'}) async {
    final r = await _db.rpc('encaisser_facture', params: {
      'p_vente': venteId,
      'p_moyen': moyen,
      'p_jour': iso(aujourdhui()),
    });
    return r == null ? 0 : num.parse('$r').round();
  }

  // ── LE STOCK D'ALVÉOLES ────────────────────────────────────────────
  /// Le stock, recalcule par la base : ramasse moins vendu moins sorti.
  /// Rien n est range nulle part, donc rien ne peut deriver. Voir
  /// sql/18_idiama_stock_oeufs.sql.
  static Future<StockOeufs> stockOeufs({String? fermeId, DateTime? jour}) async {
    final r = await _db.rpc('stock_oeufs', params: {
      'p_ferme': fermeId,
      'p_jour': iso(jour ?? aujourdhui()),
    });
    if (r is! List || r.isEmpty) return StockOeufs.vide;
    return StockOeufs.depuis(r.first as Map<String, dynamic>);
  }

  /// Ce qui est entre et sorti sur une periode, et le reste au premier
  /// et au dernier jour. [fin] est EXCLUE.
  static Future<StockOeufsPeriode> stockOeufsEntre({
    required DateTime debut,
    required DateTime fin,
    String? fermeId,
  }) async {
    final r = await _db.rpc('stock_oeufs_entre', params: {
      'p_debut': iso(debut),
      'p_fin': iso(fin),
      'p_ferme': fermeId,
    });
    if (r is! List || r.isEmpty) return StockOeufsPeriode.vide;
    return StockOeufsPeriode.depuis(r.first as Map<String, dynamic>);
  }

  /// Les alveoles sorties du stock sans etre vendues : casse,
  /// consommation de la ferme, dons, oeufs mis a couver.
  static Future<List<SortieOeufs>> sortiesOeufs({String? fermeId}) async {
    var q = _db.from('sorties_oeufs').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('date', ascending: false).limit(400);
    return r.map<SortieOeufs>((m) => SortieOeufs.depuis(m)).toList();
  }

  static Future<void> enregistrerSortieOeufs(Map<String, dynamic> champs) =>
      _db.from('sorties_oeufs').insert(champs);

  static Future<void> supprimerSortieOeufs(String id) =>
      _db.from('sorties_oeufs').delete().eq('id', id);

  /// Les alveoles deja en magasin le jour de l installation.
  /// Sans ce nombre, le stock d une ferme qui avait du stock avant
  /// l application reste negatif pour toujours.
  static Future<void> poserStockDepart(
          String fermeId, int nombre, DateTime jour) =>
      _db.rpc('poser_stock_depart', params: {
        'p_ferme': fermeId,
        'p_nombre': nombre,
        'p_jour': iso(jour),
      });

  // ── LE CARNET DES CREDITS ──────────────────────────────────────────
  /// Ce que chaque client doit, calcule par la base. Voir sql/19.
  static Future<List<LigneCarnet>> carnet({String? fermeId}) async {
    final r = await _db.rpc('carnet_clients', params: {'p_ferme': fermeId});
    if (r is! List) return [];
    return r
        .map<LigneCarnet>(
            (m) => LigneCarnet.depuis(m as Map<String, dynamic>))
        .toList();
  }

  /// Le detail d un client : facture par facture, ce qui reste du.
  static Future<List<LigneFacture>> carnetDe(String clientId) async {
    final r = await _db
        .rpc('carnet_client_detail', params: {'p_client': clientId});
    if (r is! List) return [];
    return r
        .map<LigneFacture>(
            (m) => LigneFacture.depuis(m as Map<String, dynamic>))
        .toList();
  }

  static Future<List<Versement>> versements({String? fermeId}) async {
    var q = _db.from('versements').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('date', ascending: false).limit(1000);
    return r.map<Versement>((m) => Versement.depuis(m)).toList();
  }

  /// Une somme apportee par le client, repartie par la BASE sur ses
  /// factures ouvertes, la plus ancienne d abord. Fait depuis le
  /// telephone, un reseau qui coupe au milieu aurait laisse la
  /// repartition a moitie faite. Voir sql/19.
  static Future<void> verser(String clientId, int montant,
          {String moyen = 'especes', String note = ''}) =>
      _db.rpc('verser', params: {
        'p_client': clientId,
        'p_montant': montant,
        'p_moyen': moyen,
        'p_jour': iso(aujourdhui()),
        'p_note': note,
      });

  static Future<void> supprimerVersement(String id) =>
      _db.from('versements').delete().eq('id', id);

  // ── LES COMMANDES ──────────────────────────────────────────────────
  static Future<List<Commande>> commandes({String? fermeId}) async {
    var q = _db.from('commandes').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('date', ascending: false).limit(800);
    return r.map<Commande>((m) => Commande.depuis(m)).toList();
  }

  static Future<void> enregistrerCommande(Map<String, dynamic> champs) =>
      _db.from('commandes').insert(champs);

  static Future<void> majCommande(String id, Map<String, dynamic> champs) =>
      _db.from('commandes').update(champs).eq('id', id);

  static Future<void> supprimerCommande(String id) =>
      _db.from('commandes').delete().eq('id', id);

  /// Livrer : la facture, la recette et la sortie de stock partent
  /// ensemble, par la meme porte que n importe quelle vente. Rend le
  /// numero de facture.
  static Future<String> livrerCommande(String id,
      {bool paye = true, DateTime? jour}) async {
    final r = await _db.rpc('livrer_commande', params: {
      'p_commande': id,
      'p_paye': paye,
      'p_jour': iso(jour ?? aujourdhui()),
    });
    return '${r ?? ''}';
  }

  // ── SANTÉ : MORTALITÉ ET VACCINS ───────────────────────────────────
  /// Une ligne par batiment et par jour. 500 lignes, c etait un mois et
  /// demi pour une dizaine de batiments : les « morts aujourd hui » de
  /// l administrateur, toutes fermes confondues, tombaient en silence.
  static Future<List<Mortalite>> mortalites({String? fermeId}) async {
    var q = _db.from('mortalites').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('date', ascending: false).limit(4000);
    return r.map<Mortalite>((m) => Mortalite.depuis(m)).toList();
  }

  /// Une seule ligne par bâtiment et par jour : resaisir corrige.
  static Future<void> enregistrerMortalite(Map<String, dynamic> champs) =>
      _db.from('mortalites').upsert(champs, onConflict: 'batiment_id,date');

  static Future<void> supprimerMortalite(String id) =>
      _db.from('mortalites').delete().eq('id', id);

  static Future<List<Vaccination>> vaccinations({String? fermeId}) async {
    var q = _db.from('vaccinations').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('date_faite', ascending: false).limit(500);
    return r.map<Vaccination>((m) => Vaccination.depuis(m)).toList();
  }

  static Future<void> enregistrerVaccination(Map<String, dynamic> champs) =>
      _db.from('vaccinations').upsert(champs,
          onConflict: 'batiment_id,vaccin,age_jours');

  static Future<void> supprimerVaccination(String id) =>
      _db.from('vaccinations').delete().eq('id', id);

  // ── PHOTOS ─────────────────────────────────────────────────────────
  static Future<List<Photo>> photos({String? fermeId}) async {
    var q = _db.from('photos').select();
    if (fermeId != null) q = q.eq('ferme_id', fermeId);
    final r = await q.order('cree_le', ascending: false).limit(300);
    return r.map<Photo>((m) => Photo.depuis(m)).toList();
  }

  static Future<void> creerPhoto(Map<String, dynamic> champs) =>
      _db.from('photos').insert(champs);

  static Future<void> supprimerPhoto(String id) =>
      _db.from('photos').delete().eq('id', id);

  // ── ARTICLES PERSONNALISÉS ─────────────────────────────────────────
  static Future<Map<String, List<String>>> articlesPerso() async {
    final r = await _db.from('articles_perso').select();
    final parCategorie = <String, List<String>>{};
    for (final m in r) {
      parCategorie
          .putIfAbsent('${m['categorie']}', () => [])
          .add('${m['nom']}');
    }
    return parCategorie;
  }

  static Future<void> ajouterArticle(
          String? fermeId, String categorie, String nom) =>
      _db.from('articles_perso').upsert({
        'ferme_id': fermeId,
        'categorie': categorie,
        'nom': nom,
      }, onConflict: 'ferme_id,categorie,nom');

  // ── FICHIERS (photos, pièces d'identité, reçus) ────────────────────
  static Future<String> envoyerFichier(
      FichierChoisi fichier, String dossier) async {
    final chemin =
        '$dossier/${DateTime.now().microsecondsSinceEpoch}.${fichier.extension}';
    await _db.storage.from('documents').uploadBinary(
          chemin,
          fichier.octets,
          fileOptions: FileOptions(contentType: fichier.typeMime),
        );
    return _db.storage.from('documents').getPublicUrl(chemin);
  }

  /// Envoie plusieurs images d'un coup et rend leurs adresses.
  static Future<List<String>> envoyerFichiers(
      List<FichierChoisi> fichiers, String dossier) async {
    final liens = <String>[];
    for (final f in fichiers) {
      liens.add(await envoyerFichier(f, dossier));
    }
    return liens;
  }
}
