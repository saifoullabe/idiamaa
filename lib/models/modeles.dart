// Les objets de la ferme, tels qu'ils arrivent de la base.

int _int(dynamic v) => v == null ? 0 : (v is int ? v : num.parse('$v').round());
double _dbl(dynamic v) =>
    v == null ? 0 : (v is double ? v : num.parse('$v').toDouble());
String _txt(dynamic v) => v?.toString() ?? '';
DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v');

/// Les adresses des fichiers rangés dans Storage. Une colonne absente
/// vaut liste vide — jamais null, pour qu'aucun écran n'ait à s'en méfier.
List<String> _liens(dynamic v) => ((v as List?) ?? const [])
    .map((e) => e.toString())
    .where((e) => e.isNotEmpty)
    .toList();

class Ferme {
  final String id;
  final String nom;
  final String adresse;
  final String ville;
  final String statut;
  final String? gerantId;
  final int prixAlveole;
  final String notes;
  final double? latitude;
  final double? longitude;
  final int rayonMetres;

  /// Qui a posé le repère de la ferme. Vide quand c'est
  /// l'administrateur ; renseigné quand c'est le premier pointage d'un
  /// fermier — et dans ce cas il faut que l'administrateur regarde.
  final String? positionPoseePar;
  final DateTime? positionPoseeLe;
  final bool positionConfirmee;

  Ferme.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        nom = _txt(m['nom']),
        adresse = _txt(m['adresse']),
        ville = _txt(m['ville']),
        statut = _txt(m['statut']),
        gerantId = m['gerant_id'] as String?,
        prixAlveole = _int(m['prix_alveole']),
        notes = _txt(m['notes']),
        latitude = m['latitude'] == null ? null : _dbl(m['latitude']),
        longitude = m['longitude'] == null ? null : _dbl(m['longitude']),
        rayonMetres = m['rayon_metres'] == null ? 300 : _int(m['rayon_metres']),
        positionPoseePar = m['position_posee_par'] as String?,
        positionPoseeLe = _date(m['position_posee_le']),
        // Une clé absente ne doit pas faire croire que c'est confirmé.
        positionConfirmee = m['position_confirmee'] == true;

  bool get suspendue => statut == 'Suspendue';
  bool get active => statut == 'Actif';
}

class Profil {
  final String id;
  final String login;
  final String nom;
  final String prenom;
  final String role;
  final String? fermeId;
  final String tel;
  final String tel2;
  final DateTime? dateNaissance;
  final String lieuNaissance;
  final String pere;
  final String mere;
  final String quartier;
  final String commune;
  final DateTime? dateEmbauche;
  final int salaire;
  final String notes;
  final String? photoUrl;
  final String? pieceUrl;
  final String? contratUrl;
  final bool suspendu;
  final DateTime? creeLe;

  Profil.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        login = _txt(m['login']),
        nom = _txt(m['nom']),
        prenom = _txt(m['prenom']),
        role = _txt(m['role']),
        fermeId = m['ferme_id'] as String?,
        tel = _txt(m['tel']),
        tel2 = _txt(m['tel2']),
        dateNaissance = _date(m['date_naissance']),
        lieuNaissance = _txt(m['lieu_naissance']),
        pere = _txt(m['pere']),
        mere = _txt(m['mere']),
        quartier = _txt(m['quartier']),
        commune = _txt(m['commune']),
        dateEmbauche = _date(m['date_embauche']),
        salaire = _int(m['salaire']),
        notes = _txt(m['notes']),
        photoUrl = m['photo_url'] as String?,
        pieceUrl = m['piece_url'] as String?,
        contratUrl = m['contrat_url'] as String?,
        suspendu = m['suspendu'] == true,
        creeLe = _date(m['cree_le']);

  String get nomComplet => '$nom $prenom'.trim();
  bool get estAdmin => role == 'admin';
  bool get estGerant => role == 'gerant';
  bool get estFermier => role == 'fermier';
}

class Batiment {
  final String id;
  final String fermeId;
  final String nom;
  final String type;

  /// L'effectif MIS EN PLACE au départ — les poussins arrivés le premier
  /// jour. L'effectif vivant se calcule en retranchant les morts.
  final int nbPoules;
  final int prixAlveole;
  final int surface;
  final String etat;

  /// Le jour d'arrivage. C'est le point zéro : il donne l'âge du lot,
  /// et l'âge commande le calendrier vaccinal et la ponte attendue.
  final DateTime? dateMiseEnPlace;

  /// Qui a renseigne le nombre de poulets. Vide quand c'est un
  /// responsable ; renseigne quand c'est le fermier, et il faut alors
  /// que l'administrateur regarde.
  final String? effectifPosePar;
  final DateTime? effectifPoseLe;
  final bool effectifConfirme;

  Batiment.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        nom = _txt(m['nom']),
        type = _txt(m['type']),
        nbPoules = _int(m['nb_poules']),
        prixAlveole = _int(m['prix_alveole']),
        surface = _int(m['surface']),
        etat = _txt(m['etat']),
        dateMiseEnPlace = _date(m['date_mise_en_place']),
        effectifPosePar = m['effectif_pose_par'] as String?,
        effectifPoseLe = _date(m['effectif_pose_le']),
        // Une cle absente ne doit pas faire croire que c'est verifie.
        effectifConfirme = m['effectif_confirme'] == true;

  /// Âge du lot en jours. -1 si la date d'arrivage n'est pas renseignée.
  int get ageJours => dateMiseEnPlace == null
      ? -1
      : DateTime.now().difference(dateMiseEnPlace!).inDays;

  int get ageSemaines => ageJours < 0 ? -1 : ageJours ~/ 7;

  bool get ageConnu => dateMiseEnPlace != null;

  /// La date à laquelle le lot atteindra cet âge.
  DateTime? dateAuJour(int jour) =>
      dateMiseEnPlace?.add(Duration(days: jour));
}

/// Des poules mortes un jour donné, dans un bâtiment donné.
class Mortalite {
  final String id;
  final String fermeId;
  final String batimentId;
  final String auteurId;
  final String roleAuteur;
  final DateTime? date;
  final int nombre;
  final String cause;
  final String note;
  final List<String> photos;

  Mortalite.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        batimentId = _txt(m['batiment_id']),
        auteurId = _txt(m['auteur_id']),
        roleAuteur = _txt(m['role_auteur']),
        date = _date(m['date']),
        nombre = _int(m['nombre']),
        cause = _txt(m['cause']),
        note = _txt(m['note']),
        photos = _liens(m['photos']);
}

/// Un vaccin réellement administré à un lot.
class Vaccination {
  final String id;
  final String fermeId;
  final String batimentId;
  final String auteurId;
  final String vaccin;
  final int ageJours;
  final DateTime? dateFaite;
  final String note;
  final List<String> photos;

  Vaccination.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        batimentId = _txt(m['batiment_id']),
        auteurId = _txt(m['auteur_id']),
        vaccin = _txt(m['vaccin']),
        ageJours = _int(m['age_jours']),
        dateFaite = _date(m['date_faite']),
        note = _txt(m['note']),
        photos = _liens(m['photos']);
}

/// Une saisie d'argent ou de production, avec son parcours de validation.
abstract class Saisie {
  String get id;
  String get fermeId;
  String get auteurId;
  String get statut;
  DateTime? get date;
  int get montant;
}

class Recette implements Saisie {
  @override
  final String id;
  @override
  final String fermeId;
  @override
  final String auteurId;
  final String roleAuteur;
  final String produit;
  final double quantite;
  final int prixUnitaire;
  @override
  final int montant;
  final String description;
  @override
  final DateTime? date;
  @override
  final String statut;
  final String motifRejet;

  Recette.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        auteurId = _txt(m['auteur_id']),
        roleAuteur = _txt(m['role_auteur']),
        produit = _txt(m['produit']),
        quantite = _dbl(m['quantite']),
        prixUnitaire = _int(m['prix_unitaire']),
        montant = _int(m['montant']),
        description = _txt(m['description']),
        date = _date(m['date']),
        statut = _txt(m['statut']),
        motifRejet = _txt(m['motif_rejet']);
}

class Depense implements Saisie {
  @override
  final String id;
  @override
  final String fermeId;
  @override
  final String auteurId;
  final String roleAuteur;
  final String categorie;
  final String article;
  final double quantite;
  final String unite;
  final int prixUnitaire;
  @override
  final int montant;
  final String description;
  @override
  final DateTime? date;
  @override
  final String statut;
  final String motifRejet;

  Depense.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        auteurId = _txt(m['auteur_id']),
        roleAuteur = _txt(m['role_auteur']),
        categorie = _txt(m['categorie']),
        article = _txt(m['article']),
        quantite = _dbl(m['quantite']),
        unite = _txt(m['unite']),
        prixUnitaire = _int(m['prix_unitaire']),
        montant = _int(m['montant']),
        description = _txt(m['description']),
        date = _date(m['date']),
        statut = _txt(m['statut']),
        motifRejet = _txt(m['motif_rejet']);
}

class Production implements Saisie {
  @override
  final String id;
  @override
  final String fermeId;
  final String batimentId;
  @override
  final String auteurId;
  final String roleAuteur;
  @override
  final DateTime? date;
  final int nbAlveoles;
  final int oeufs;
  final int valeur;
  @override
  final String statut;
  final String motifRejet;

  Production.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        batimentId = _txt(m['batiment_id']),
        auteurId = _txt(m['auteur_id']),
        roleAuteur = _txt(m['role_auteur']),
        date = _date(m['date']),
        nbAlveoles = _int(m['nb_alveoles']),
        oeufs = _int(m['oeufs']),
        valeur = _int(m['valeur']),
        statut = _txt(m['statut']),
        motifRejet = _txt(m['motif_rejet']);

  @override
  int get montant => valeur;
}

class Depot implements Saisie {
  @override
  final String id;
  @override
  final String fermeId;
  @override
  final String auteurId;
  final String roleAuteur;
  @override
  final int montant;
  @override
  final DateTime? date;
  final String reference;
  final String motif;
  final List<String> fichiers;
  @override
  final String statut;
  final String motifRejet;

  Depot.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        auteurId = _txt(m['auteur_id']),
        roleAuteur = _txt(m['role_auteur']),
        montant = _int(m['montant']),
        date = _date(m['date']),
        reference = _txt(m['reference']),
        motif = _txt(m['motif']),
        fichiers = ((m['fichiers'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        statut = _txt(m['statut']),
        motifRejet = _txt(m['motif_rejet']);
}

class Pointage {
  final String id;
  final String profilId;
  final String? fermeId;
  final DateTime debut;
  final DateTime? fin;
  final int? duree;
  final String statut;

  /// Vrai seulement si la base a bien renvoyé la colonne et qu'elle vaut
  /// « vrai ». Une clé absente ne doit jamais faire croire à une sortie
  /// automatique.
  final bool sortieAuto;
  final String motifSortie;

  Pointage.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        profilId = _txt(m['profil_id']),
        fermeId = m['ferme_id'] as String?,
        debut = _date(m['debut']) ?? DateTime.now(),
        fin = _date(m['fin']),
        duree = m['duree'] == null ? null : _int(m['duree']),
        statut = _txt(m['statut']),
        sortieAuto = m['sortie_auto'] == true,
        motifSortie = _txt(m['motif_sortie']);

  bool get enCours => statut == 'en_cours';

  /// Durée réelle : celle enregistrée, ou celle qui court depuis l'arrivée.
  int get dureeSecondes =>
      duree ?? DateTime.now().difference(debut.toLocal()).inSeconds;
}

class Stock {
  final String id;
  final String fermeId;
  final String nom;
  final String categorie;
  final String unite;
  final double quantite;
  final double seuilMin;
  final String note;

  Stock.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        nom = _txt(m['nom']),
        categorie = _txt(m['categorie']),
        unite = _txt(m['unite']),
        quantite = _dbl(m['quantite']),
        seuilMin = _dbl(m['seuil_min']),
        note = _txt(m['note']);

  /// 0 → 100 : le remplissage affiché sur la jauge.
  int get niveau {
    final plafond = seuilMin > 0 ? seuilMin * 3 : 100;
    return (quantite / plafond * 100).clamp(0, 100).round();
  }

  bool get critique => niveau <= 30;
  bool get faible => niveau > 30 && niveau <= 60;
}

class MouvementStock {
  final String id;
  final String stockId;
  final String auteurId;
  final String type;
  final double quantite;
  final String unite;
  final String note;
  final DateTime? creeLe;

  MouvementStock.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        stockId = _txt(m['stock_id']),
        auteurId = _txt(m['auteur_id']),
        type = _txt(m['type']),
        quantite = _dbl(m['quantite']),
        unite = _txt(m['unite']),
        note = _txt(m['note']),
        creeLe = _date(m['cree_le']);

  bool get estEntree => type == 'entree';
}

class Signalement {
  final String id;
  final String fermeId;
  final String auteurId;
  final String? batimentId;
  final String titre;
  final String priorite;
  final String description;
  final DateTime? date;
  final String statut;
  final String reponse;
  final List<String> photos;

  Signalement.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        auteurId = _txt(m['auteur_id']),
        batimentId = m['batiment_id'] as String?,
        titre = _txt(m['titre']),
        priorite = _txt(m['priorite']),
        description = _txt(m['description']),
        date = _date(m['date']),
        statut = _txt(m['statut']),
        reponse = _txt(m['reponse']),
        photos = _liens(m['photos']);

  bool get ouvert => statut == 'ouvert';
}

class Rapport {
  final String id;
  final String fermeId;
  final String auteurId;
  final String titre;
  final String activites;
  final String observations;
  final DateTime? date;
  final List<String> photos;

  Rapport.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        auteurId = _txt(m['auteur_id']),
        titre = _txt(m['titre']),
        activites = _txt(m['activites']),
        observations = _txt(m['observations']),
        date = _date(m['date']),
        photos = _liens(m['photos']);
}

/// Un revendeur, un particulier, un restaurant — quelqu'un qui achète
/// les œufs de la ferme. La fiche est tenue par le gérant.
class Client {
  final String id;
  final String fermeId;
  final String? creePar;
  final String nom;
  final String type;
  final String telephone;
  final String telephone2;
  final String adresse;
  final String note;
  final bool actif;
  final DateTime? creeLe;

  Client.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        creePar = m['cree_par'] as String?,
        nom = _txt(m['nom']),
        type = _txt(m['type']),
        telephone = _txt(m['telephone']),
        telephone2 = _txt(m['telephone2']),
        adresse = _txt(m['adresse']),
        note = _txt(m['note']),
        actif = m['actif'] != false,
        creeLe = _date(m['cree_le']);
}

/// Un achat d'un client : la date, le nombre d'alvéoles, le prix de
/// l'alvéole, le total — et son numéro de facture.
class Vente {
  final String id;
  final String clientId;
  final String fermeId;
  final String auteurId;
  final String roleAuteur;
  final String? recetteId;
  final String reference;
  final DateTime? date;
  final int nbAlveoles;
  final int prixAlveole;
  final int montant;
  final bool paye;
  final String note;

  Vente.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        clientId = _txt(m['client_id']),
        fermeId = _txt(m['ferme_id']),
        auteurId = _txt(m['auteur_id']),
        roleAuteur = _txt(m['role_auteur']),
        recetteId = m['recette_id'] as String?,
        reference = _txt(m['reference']),
        date = _date(m['date']),
        nbAlveoles = _int(m['nb_alveoles']),
        prixAlveole = _int(m['prix_alveole']),
        montant = _int(m['montant']),
        paye = m['paye'] != false,
        note = _txt(m['note']);

  /// Combien d'œufs cet achat représente.
  int get oeufs => nbAlveoles * 30;
}

/// Une photo envoyée seule, depuis l'espace « Photos ».
/// L'image vit dans Supabase Storage ; ici on ne garde que son adresse.
class Photo {
  final String id;
  final String fermeId;
  final String auteurId;
  final String roleAuteur;
  final String url;
  final String note;
  final String? batimentId;
  final DateTime? date;
  final DateTime? creeLe;

  Photo.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        auteurId = _txt(m['auteur_id']),
        roleAuteur = _txt(m['role_auteur']),
        url = _txt(m['url']),
        note = _txt(m['note']),
        batimentId = m['batiment_id'] as String?,
        date = _date(m['date']),
        creeLe = _date(m['cree_le']);
}

/// Le moment ou un fermier est sorti du perimetre de sa ferme.
/// La base l'ecrit toute seule pendant le suivi : c'est elle qui
/// tranche, pas le telephone.
class SortieZone {
  final String id;
  final String? pointageId;
  final String profilId;
  final String? fermeId;
  final DateTime? moment;
  final double? latitude;
  final double? longitude;
  final int? distance;
  final bool vuParAdmin;

  SortieZone.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        pointageId = m['pointage_id'] as String?,
        profilId = _txt(m['profil_id']),
        fermeId = m['ferme_id'] as String?,
        moment = _date(m['moment']),
        latitude = m['latitude'] == null ? null : _dbl(m['latitude']),
        longitude = m['longitude'] == null ? null : _dbl(m['longitude']),
        distance = m['distance'] == null ? null : _int(m['distance']),
        vuParAdmin = m['vu_par_admin'] == true;
}

/// Un point du chemin parcouru : ou etait la personne, et quand.
class Trajet {
  final String id;
  final String pointageId;
  final String profilId;
  final String? fermeId;
  final DateTime? moment;
  final double latitude;
  final double longitude;
  final int? distance;

  Trajet.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        pointageId = _txt(m['pointage_id']),
        profilId = _txt(m['profil_id']),
        fermeId = m['ferme_id'] as String?,
        moment = _date(m['moment']),
        latitude = _dbl(m['latitude']),
        longitude = _dbl(m['longitude']),
        distance = m['distance'] == null ? null : _int(m['distance']);
}

/// Le stock d'alvéoles d'une ferme, tel que la BASE le recalcule.
///
/// Rien n'est rangé nulle part : le stock est recalculé depuis ce qui
/// est déjà écrit — ramassé moins vendu moins sorti. Un stock gardé
/// comme un nombre dérive dès qu'une facture est modifiée ou qu'une
/// saisie est rejetée, et personne ne s'en aperçoit avant l'inventaire.
/// Voir sql/18_idiama_stock_oeufs.sql.
class StockOeufs {
  /// Alvéoles ramassées et validées.
  final int ramasse;

  /// Ramassées mais pas encore validées. Elles sont PHYSIQUEMENT là :
  /// elles comptent dans le stock, et l'écran les signale à part.
  final int ramasseAttente;

  final int vendu;

  /// Casse, consommation de la ferme, dons, œufs mis à couver.
  final int sorti;

  /// Ce qu'il y a dans le magasin, attente comprise.
  final int reste;

  /// Ce qui est certain, sans l'attente.
  final int resteValide;

  const StockOeufs({
    required this.ramasse,
    required this.ramasseAttente,
    required this.vendu,
    required this.sorti,
    required this.reste,
    required this.resteValide,
  });

  static const vide = StockOeufs(
    ramasse: 0,
    ramasseAttente: 0,
    vendu: 0,
    sorti: 0,
    reste: 0,
    resteValide: 0,
  );

  StockOeufs.depuis(Map<String, dynamic> m)
      : ramasse = _int(m['ramasse']),
        ramasseAttente = _int(m['ramasse_attente']),
        vendu = _int(m['vendu']),
        sorti = _int(m['sorti']),
        reste = _int(m['reste']),
        resteValide = _int(m['reste_valide']);
}

/// Le mouvement du stock d'alvéoles sur une période : ce qui est entré,
/// ce qui est sorti, et le reste au premier et au dernier jour.
class StockOeufsPeriode {
  final int ramasse;
  final int ramasseAttente;
  final int vendu;
  final int sorti;
  final int montantVendu;
  final int resteDebut;
  final int resteFin;

  const StockOeufsPeriode({
    required this.ramasse,
    required this.ramasseAttente,
    required this.vendu,
    required this.sorti,
    required this.montantVendu,
    required this.resteDebut,
    required this.resteFin,
  });

  static const vide = StockOeufsPeriode(
    ramasse: 0,
    ramasseAttente: 0,
    vendu: 0,
    sorti: 0,
    montantVendu: 0,
    resteDebut: 0,
    resteFin: 0,
  );

  StockOeufsPeriode.depuis(Map<String, dynamic> m)
      : ramasse = _int(m['ramasse']),
        ramasseAttente = _int(m['ramasse_attente']),
        vendu = _int(m['vendu']),
        sorti = _int(m['sorti']),
        montantVendu = _int(m['montant_vendu']),
        resteDebut = _int(m['reste_debut']),
        resteFin = _int(m['reste_fin']);

  /// Le prix moyen auquel l'alvéole est partie sur la période.
  int get prixMoyen => vendu > 0 ? (montantVendu / vendu).round() : 0;
}

/// Des alvéoles sorties du stock sans être vendues.
class SortieOeufs {
  final String id;
  final String fermeId;
  final String auteurId;
  final String roleAuteur;
  final DateTime? date;
  final int nbAlveoles;
  final String motif;
  final String note;

  SortieOeufs.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        auteurId = _txt(m['auteur_id']),
        roleAuteur = _txt(m['role_auteur']),
        date = _date(m['date']),
        nbAlveoles = _int(m['nb_alveoles']),
        motif = _txt(m['motif']),
        note = _txt(m['note']);
}

/// Une ligne du carnet : ce qu'un client doit, ce qu'il a versé.
///
/// Calculé par la BASE. Une facture marquée « payée » est soldée : elle
/// sort du calcul, ses versements avec elle — sinon une facture réglée
/// comptant puis pointée à la main aurait été déduite deux fois.
/// Voir sql/19_idiama_carnet_commandes.sql.
class LigneCarnet {
  final String clientId;
  final String fermeId;
  final String nom;
  final String telephone;

  /// Le total des factures encore ouvertes.
  final int facture;

  /// Ce que le client a versé dessus.
  final int verse;

  /// Ce qu'il reste à payer. Jamais négatif : un éleveur ne doit pas
  /// lire une dette en dessous de zéro.
  final int reste;

  /// Ce qu'il a versé EN TROP, le cas échéant.
  final int avance;

  final int facturesOuvertes;
  final DateTime? derniereFacture;
  final DateTime? dernierVersement;

  LigneCarnet.depuis(Map<String, dynamic> m)
      : clientId = _txt(m['client_id']),
        fermeId = _txt(m['ferme_id']),
        nom = _txt(m['nom']),
        telephone = _txt(m['telephone']),
        facture = _int(m['facture']),
        verse = _int(m['verse']),
        reste = _int(m['reste']),
        avance = _int(m['avance']),
        facturesOuvertes = _int(m['factures_ouvertes']),
        derniereFacture = _date(m['derniere_facture']),
        dernierVersement = _date(m['dernier_versement']);
}

/// Une facture du carnet d'un client, avec ce qui reste dû dessus.
class LigneFacture {
  final String venteId;
  final String reference;
  final DateTime? date;
  final int montant;
  final int verse;
  final int reste;
  final bool paye;

  LigneFacture.depuis(Map<String, dynamic> m)
      : venteId = _txt(m['vente_id']),
        reference = _txt(m['reference']),
        date = _date(m['date']),
        montant = _int(m['montant']),
        verse = _int(m['verse']),
        reste = _int(m['reste']),
        paye = m['paye'] == true;

  bool get soldee => paye || reste <= 0;
}

/// Un versement reçu d'un client.
class Versement {
  final String id;
  final String fermeId;
  final String clientId;
  final String? venteId;
  final String auteurId;
  final String roleAuteur;
  final DateTime? date;
  final int montant;
  final String moyen;
  final String note;

  Versement.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        clientId = _txt(m['client_id']),
        venteId = m['vente_id'] as String?,
        auteurId = _txt(m['auteur_id']),
        roleAuteur = _txt(m['role_auteur']),
        date = _date(m['date']),
        montant = _int(m['montant']),
        moyen = _txt(m['moyen']),
        note = _txt(m['note']);
}

/// Une commande : ce qu'un client a demandé, et pour quand.
///
/// Tant qu'elle attend, elle ne compte nulle part — ni dans les
/// recettes, ni dans le stock. C'est à la livraison qu'elle devient une
/// facture.
class Commande {
  final String id;
  final String fermeId;
  final String clientId;
  final String auteurId;
  final String roleAuteur;
  final String reference;
  final DateTime? date;
  final DateTime? dateLivraison;
  final int nbAlveoles;
  final int prixAlveole;
  final int montant;
  final String statut;
  final String? venteId;
  final String note;

  Commande.depuis(Map<String, dynamic> m)
      : id = _txt(m['id']),
        fermeId = _txt(m['ferme_id']),
        clientId = _txt(m['client_id']),
        auteurId = _txt(m['auteur_id']),
        roleAuteur = _txt(m['role_auteur']),
        reference = _txt(m['reference']),
        date = _date(m['date']),
        dateLivraison = _date(m['date_livraison']),
        nbAlveoles = _int(m['nb_alveoles']),
        prixAlveole = _int(m['prix_alveole']),
        montant = _int(m['montant']),
        statut = _txt(m['statut']),
        venteId = m['vente_id'] as String?,
        note = _txt(m['note']);

  bool get attend => statut == 'attente' || statut == 'prete';
  bool get livree => statut == 'livree';
  bool get annulee => statut == 'annulee';

  /// En retard si le jour de livraison est passé et qu'elle attend
  /// toujours.
  bool enRetard(DateTime aujourd) =>
      attend && dateLivraison != null && dateLivraison!.isBefore(aujourd);
}
