import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/constantes.dart';
import '../core/facture.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../data/api.dart';
import '../data/etat.dart';
import '../models/modeles.dart';
import '../widgets/communs.dart';
import 'formulaires.dart';

/// Les revendeurs de la ferme et tout ce qu'ils ont acheté.
/// Le gérant tient les fiches ; l'administrateur voit celles de toutes
/// ses fermes. Chaque achat porte un numéro de facture donné par la
/// base, et chaque facture se retire en PDF.
class EcranClients extends StatefulWidget {
  const EcranClients({super.key});

  @override
  State<EcranClients> createState() => _EcranClientsState();
}

class _EcranClientsState extends State<EcranClients> {
  String? _ferme;
  String _cherche = '';
  bool _masquerInactifs = true;
  final _ouverts = <String>{};

  @override
  Widget build(BuildContext context) {
    final etat = context.watch<Etat>();

    final recherche = _cherche.trim().toLowerCase();
    final clients = etat.clients.where((c) {
      if (_ferme != null && c.fermeId != _ferme) return false;
      if (_masquerInactifs && !c.actif) return false;
      if (recherche.isEmpty) return true;
      return c.nom.toLowerCase().contains(recherche) ||
          c.telephone.contains(recherche) ||
          c.adresse.toLowerCase().contains(recherche);
    }).toList();

    final visibles = clients.map((c) => c.id).toSet();
    final ventes =
        etat.ventes.where((v) => visibles.contains(v.clientId)).toList();
    final total = ventes.fold<int>(0, (s, v) => s + v.montant);
    final impaye =
        ventes.where((v) => !v.paye).fold<int>(0, (s, v) => s + v.montant);
    final alveoles = ventes.fold<int>(0, (s, v) => s + v.nbAlveoles);
    // Le carnet déduit les versements partiels, que la somme des
    // factures impayées ignorait : un client ayant versé la moitié
    // apparaissait devoir la totalité.
    final lignesVues =
        etat.carnet.where((l) => visibles.contains(l.clientId)).toList();
    final duCarnet = lignesVues.fold<int>(0, (s, l) => s + l.reste);
    // Le carnet muet alors que des factures sont ouvertes : il n'est
    // pas encore en service. On ne dit surtout pas « tout est payé ».
    final carnetMuet = etat.carnet.isEmpty &&
        ventes.any((v) => !v.paye);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: RefreshIndicator(
        onRefresh: etat.rafraichir,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
          children: [
            _filtres(context, etat),
            const SizedBox(height: 14),
            GrilleChiffres([
              CarteChiffre(
                  libelle: 'Chiffre d’affaires',
                  valeur: gnfCourt(total),
                  complement: '${ventes.length} achat(s)',
                  couleur: Palette.vert,
                  icone: Icons.trending_up_rounded),
              CarteChiffre(
                  libelle: 'Alvéoles vendues',
                  valeur: nb(alveoles),
                  complement: '${nb(alveoles * 30)} œufs',
                  couleur: Palette.or,
                  icone: Icons.egg_outlined),
              CarteChiffre(
                  libelle: 'Reste à encaisser',
                  valeur: carnetMuet ? '—' : gnfCourt(duCarnet),
                  complement: carnetMuet
                      ? 'carnet pas encore en service'
                      : (duCarnet == 0
                          ? 'tout est payé'
                          : (lignesVues.where((l) => l.reste > 0).length == 1
                              ? 'un client'
                              : '${lignesVues.where((l) => l.reste > 0).length} clients')),
                  couleur: carnetMuet
                      ? Palette.orFonce
                      : (duCarnet == 0 ? Palette.gris : Palette.rouge),
                  icone: Icons.hourglass_bottom_rounded),
              CarteChiffre(
                  libelle: 'Revendeurs',
                  valeur: '${clients.length}',
                  complement: 'fiches ouvertes',
                  couleur: Palette.bleu,
                  icone: Icons.storefront_outlined),
            ], largeurMin: 150),
            const SizedBox(height: 18),
            if (_aLivrer(etat).isNotEmpty) ...[
              TitreSection('Commandes à livrer', emoji: '📋'),
              _blocCommandes(context, etat),
              const SizedBox(height: 18),
            ],
            if (clients.isEmpty)
              Bloc(
                  enfant: Vide(
                      recherche.isNotEmpty
                          ? 'Aucun revendeur ne correspond à cette recherche'
                          : 'Aucune fiche revendeur pour l’instant',
                      icone: Icons.storefront_outlined,
                      action: etat.estFermier ? null : 'Créer une fiche',
                      auClic: () => formulaireClient(context)))
            else
              for (final c in clients) _carte(context, etat, c),
          ],
        ),
      ),
      floatingActionButton: etat.estFermier
          ? null
          : FloatingActionButton.extended(
              onPressed: () => formulaireClient(context),
              icon: const Icon(Icons.person_add_alt_rounded),
              label: const Text('Nouveau client'),
            ),
    );
  }

  /// Les commandes qui attendent d'être livrées.
  ///
  /// Une commande ne compte NULLE PART tant qu'elle attend : ni dans
  /// les recettes, ni dans le stock. C'est à la livraison qu'elle
  /// devient une facture — et c'est pour cela qu'on la montre ici, en
  /// haut : sinon elle s'oublie.
  /// Les commandes à livrer de la ferme regardée. Sans ce filtre, le
  /// bloc mélangeait les fermes chez l'administrateur, et comparait
  /// des promesses de l'une au stock de l'autre.
  List<Commande> _aLivrer(Etat etat) => etat.commandes
      .where((c) => c.attend && (_ferme == null || c.fermeId == _ferme))
      .toList();

  Widget _blocCommandes(BuildContext context, Etat etat) {
    final liste = [..._aLivrer(etat)];
    // Les plus pressées d'abord : celles dont le jour est passé.
    liste.sort((a, b) => (a.dateLivraison ?? DateTime(2100))
        .compareTo(b.dateLivraison ?? DateTime(2100)));
    final promises = liste.fold<int>(0, (s, c) => s + c.nbAlveoles);
    final enStock = etat.stock.reste;

    return Bloc(
      enfant: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Promis contre disponible : sans ce rapprochement, on vend
        // deux fois les mêmes œufs.
        Row(children: [
          Expanded(
            child: Text(
                '${nb(promises)} alvéoles promises · ${nb(enStock)} en stock',
                style: const TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w700)),
          ),
          if (promises > enStock)
            const Icon(Icons.warning_amber_rounded,
                size: 18, color: Palette.orFonce),
        ]),
        if (promises > enStock)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
                'Il manque ${nb(promises - enStock)} alvéoles pour honorer '
                'toutes les commandes.',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: Palette.orFonce)),
          ),
        const Divider(height: 20),
        for (var i = 0; i < liste.length; i++) ...[
          if (i > 0) const Divider(height: 18),
          _ligneCommande(context, etat, liste[i]),
        ],
      ]),
    );
  }

  Widget _ligneCommande(BuildContext context, Etat etat, Commande c) {
    final retard = c.enRetard(aujourdhui());
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(etat.nomClient(c.clientId),
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                  '${nb(c.nbAlveoles)} alvéoles · ${gnf(c.montant)}'
                  '${c.dateLivraison != null ? ' · pour le ${jour(c.dateLivraison)}' : ''}',
                  style: Theme.of(context).textTheme.bodySmall),
              if (retard)
                Text('En retard',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(
                            color: Palette.rouge,
                            fontWeight: FontWeight.w700)),
            ],
          ),
        ),
        if (c.statut == 'prete')
          const Padding(
            padding: EdgeInsets.only(right: 4),
            child: Icon(Icons.inventory_2_rounded,
                size: 17, color: Palette.vert),
          ),
      ]),
      const SizedBox(height: 6),
      Wrap(spacing: 4, children: [
        if (c.statut == 'attente')
          TextButton(
            style: _petit(Palette.vertMoyen),
            onPressed: () => _agirCommande(context, etat, c,
                () => Api.majCommande(c.id, {'statut': 'prete'}),
                'Commande prête'),
            child: const Text('Prête'),
          ),
        FilledButton(
          style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(fontSize: 12.5)),
          onPressed: () => _livrer(context, etat, c),
          child: const Text('Livrer'),
        ),
        TextButton(
          style: _petit(Palette.rouge),
          onPressed: () => _agirCommande(context, etat, c,
              () => Api.majCommande(c.id, {'statut': 'annulee'}),
              'Commande annulée'),
          child: const Text('Annuler'),
        ),
      ]),
    ]);
  }

  ButtonStyle _petit(Color c) => TextButton.styleFrom(
      foregroundColor: c,
      visualDensity: VisualDensity.compact,
      textStyle: const TextStyle(fontSize: 12.5));

  Future<void> _agirCommande(BuildContext context, Etat etat, Commande c,
      Future<void> Function() quoi, String dit) async {
    final erreur = await etat.agir(quoi);
    if (!context.mounted) return;
    message(context, erreur ?? dit, erreur: erreur != null);
  }

  /// Livrer : la facture, la recette et la sortie de stock partent
  /// ensemble. On demande seulement si le client paie tout de suite —
  /// sinon la somme s'inscrit à son carnet.
  Future<void> _livrer(
      BuildContext context, Etat etat, Commande c) async {
    final paye = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Livrer ${nb(c.nbAlveoles)} alvéoles'),
        content: Text(
            '${etat.nomClient(c.clientId)} · ${gnf(c.montant)}.\n\n'
            'La facture et la recette seront créées, et le stock '
            'diminuera d’autant. Le client paie-t-il maintenant ?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('Annuler')),
          TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('À crédit')),
          FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Payé')),
        ],
      ),
    );
    if (paye == null) return;
    String? ref;
    final erreur = await etat.agir(() async {
      ref = await Api.livrerCommande(c.id, paye: paye);
    });
    if (!context.mounted) return;
    message(
        context,
        erreur ??
            'Livrée — facture ${ref ?? ''}'
                '${paye ? '' : ', inscrite au carnet'}',
        erreur: erreur != null);
  }

  /// Une somme apportée par le client, sur une facture ou sur son
  /// ardoise. Jamais refusée : le gérant a l'argent dans la main.
  Future<void> _versement(
      BuildContext context, Etat etat, Client c) async {
    final champ = TextEditingController();
    var moyen = moyensPaiement.first;
    final ligne = etat.carnet.cast<LigneCarnet?>().firstWhere(
        (l) => l?.clientId == c.id,
        orElse: () => null);
    final du = ligne?.reste ?? 0;
    final montant = await showDialog<int>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d2, redessiner) => AlertDialog(
          title: Text('Versement — ${c.nom}'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
                du > 0
                    ? '${c.nom} doit ${gnf(du)}.'
                    : '${c.nom} n’a rien à payer pour l’instant. La somme '
                        'sera comptée comme une avance.',
                style: Theme.of(d2).textTheme.bodySmall),
            const SizedBox(height: 14),
            TextField(
              controller: champ,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                  labelText: 'Montant reçu (GNF)', isDense: true),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: moyen,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Moyen', isDense: true),
              items: [
                for (final m in moyensPaiement)
                  DropdownMenuItem(value: m, child: Text(libelleMoyen(m))),
              ],
              onChanged: (v) => redessiner(() => moyen = v ?? moyen),
            ),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d2),
                child: const Text('Annuler')),
            if (du > 0)
              TextButton(
                  onPressed: () => Navigator.pop(d2, du),
                  child: const Text('Tout solder')),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(d2, int.tryParse(champ.text.trim()) ?? 0),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    champ.dispose();
    if (montant == null) return;
    if (montant <= 0) {
      if (!context.mounted) return;
      message(context, 'Indiquez le montant reçu.', erreur: true);
      return;
    }
    // La base répartit la somme sur les factures ouvertes, la plus
    // ancienne d'abord : un versement qui ne se rattache à rien
    // devenait une avance qui effaçait la facture suivante.
    final erreur =
        await etat.agir(() => Api.verser(c.id, montant, moyen: moyen));
    if (!context.mounted) return;
    message(
        context,
        erreur ??
            (montant >= du && du > 0
                ? 'Versement enregistré — ardoise soldée'
                : 'Versement de ${gnf(montant)} enregistré'),
        erreur: erreur != null);
  }

  /// Une commande : ce que le client veut, et pour quand.
  Future<void> _commander(
      BuildContext context, Etat etat, Client c) async {
    final champ = TextEditingController();
    final prix = TextEditingController(
        text: '${etat.ferme(c.fermeId)?.prixAlveole ?? prixAlveoleDefaut}');
    var quand = aujourdhui().add(const Duration(days: 1));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d2, redessiner) => AlertDialog(
          title: Text('Commande — ${c.nom}'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: champ,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                  labelText: 'Nombre d’alvéoles', isDense: true),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: prix,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                  labelText: 'Prix convenu de l’alvéole (GNF)',
                  isDense: true),
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: () async {
                final j = await showDatePicker(
                  context: d2,
                  initialDate: quand,
                  firstDate: aujourdhui(),
                  lastDate: aujourdhui().add(const Duration(days: 365)),
                  locale: const Locale('fr', 'FR'),
                );
                if (j != null) redessiner(() => quand = j);
              },
              child: InputDecorator(
                decoration: const InputDecoration(
                    labelText: 'À livrer le', isDense: true),
                child: Text(jourLong(quand)),
              ),
            ),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d2),
                child: const Text('Annuler')),
            FilledButton(
                onPressed: () => Navigator.pop(d2, true),
                child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
    final nbAlv = int.tryParse(champ.text.trim()) ?? 0;
    final prixAlv = int.tryParse(prix.text.trim()) ?? 0;
    champ.dispose();
    prix.dispose();
    if (ok != true) return;
    if (nbAlv <= 0 || prixAlv <= 0) {
      if (!context.mounted) return;
      message(context, 'Indiquez les alvéoles et le prix convenu.',
          erreur: true);
      return;
    }
    final erreur = await etat.agir(() => Api.enregistrerCommande({
          'ferme_id': c.fermeId,
          'client_id': c.id,
          'auteur_id': etat.moi!.id,
          'role_auteur': etat.role,
          'date': iso(aujourdhui()),
          'date_livraison': iso(quand),
          'nb_alveoles': nbAlv,
          'prix_alveole': prixAlv,
          'statut': 'attente',
        }));
    if (!context.mounted) return;
    message(
        context,
        erreur ??
            '${nb(nbAlv)} alvéoles commandées pour le ${jour(quand)}',
        erreur: erreur != null);
  }

  Widget _filtres(BuildContext context, Etat etat) => Bloc(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        enfant: Column(children: [
          TextField(
            onChanged: (v) => setState(() => _cherche = v),
            decoration: InputDecoration(
              hintText: 'Chercher un nom, un téléphone…',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              isDense: true,
              suffixIcon: _cherche.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => setState(() => _cherche = ''),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            if (etat.estAdmin && etat.fermes.length > 1) ...[
              Expanded(
                child: DropdownButtonFormField<String?>(
                  initialValue: _ferme,
                  isDense: true,
                  decoration:
                      const InputDecoration(labelText: 'Ferme', isDense: true),
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text('Toutes les fermes')),
                    for (final f in etat.fermes)
                      DropdownMenuItem(value: f.id, child: Text(f.nom)),
                  ],
                  onChanged: (v) => setState(() => _ferme = v),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Row(children: [
                Checkbox(
                  value: _masquerInactifs,
                  visualDensity: VisualDensity.compact,
                  onChanged: (v) =>
                      setState(() => _masquerInactifs = v ?? true),
                ),
                const Flexible(
                    child: Text('Masquer les fiches fermées',
                        style: TextStyle(fontSize: 12.5))),
              ]),
            ),
          ]),
        ]),
      );

  Widget _carte(BuildContext context, Etat etat, Client c) {
    final achats = etat.ventes.where((v) => v.clientId == c.id).toList()
      ..sort((a, b) =>
          (b.date ?? DateTime(2000)).compareTo(a.date ?? DateTime(2000)));
    final total = achats.fold<int>(0, (s, v) => s + v.montant);
    // Le reste dû, versements déduits, facture par facture : la somme
    // des factures « non payées » ignorait les versements partiels et
    // restait rouge après qu'un client avait réglé.
    final du = achats.fold<int>(0, (s, v) => s + etat.resteDu(v));
    // Ce que le client a versé au-delà de ses factures. C'est le seul
    // signe qu'une facture a pu être réglée deux fois, et il n'était
    // affiché nulle part.
    final avance = etat.carnet
        .cast<LigneCarnet?>()
        .firstWhere((l) => l?.clientId == c.id, orElse: () => null)
        ?.avance ??
        0;
    final sesVersements = etat.versements
        .where((w) => w.clientId == c.id)
        .toList()
      ..sort((a, b) => (b.date ?? DateTime(2000))
          .compareTo(a.date ?? DateTime(2000)));
    final alveoles = achats.fold<int>(0, (s, v) => s + v.nbAlveoles);
    final ouvert = _ouverts.contains(c.id);
    final dernier = achats.isEmpty ? null : achats.first.date;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Bloc(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
        auClic: () => setState(
            () => ouvert ? _ouverts.remove(c.id) : _ouverts.add(c.id)),
        enfant: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Pastille(c.nom, couleur: c.actif ? Palette.vert : Palette.gris),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.nom,
                        style: const TextStyle(
                            fontSize: 15.5, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 3),
                    Text(
                        [
                          c.type,
                          if (c.telephone.isNotEmpty) c.telephone,
                          if (etat.estAdmin) etat.nomFerme(c.fermeId),
                        ].join(' · '),
                        style: Theme.of(context).textTheme.bodySmall),
                  ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(gnfCourt(total),
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Palette.vert)),
              Text('${achats.length} achat(s)',
                  style: Theme.of(context).textTheme.bodySmall),
            ]),
            Icon(ouvert ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                color: Theme.of(context).hintColor),
          ]),
          if (du > 0 || !c.actif || dernier != null) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 7, runSpacing: 7, children: [
              if (du > 0)
                Etiquette('${gnfCourt(du)} à encaisser',
                    couleur: Palette.rouge, icone: Icons.warning_amber_rounded),
              if (avance > 0)
                Etiquette('${gnfCourt(avance)} d’avance',
                    couleur: Palette.bleu, icone: Icons.savings_outlined),
              if (!c.actif)
                const Etiquette('Fiche fermée',
                    couleur: Palette.gris, icone: Icons.archive_outlined),
              if (dernier != null)
                Etiquette('Dernier achat ${jourMois(dernier)}',
                    couleur: Palette.bleu, icone: Icons.event_outlined),
              if (alveoles > 0)
                Etiquette('${nb(alveoles)} alvéoles',
                    couleur: Palette.or, icone: Icons.egg_outlined),
            ]),
          ],
          if (ouvert) ...[
            const Divider(height: 24),
            if (c.adresse.isNotEmpty)
              LigneInfo('Adresse', c.adresse, icone: Icons.place_outlined),
            if (c.telephone2.isNotEmpty)
              LigneInfo('Autre téléphone', c.telephone2,
                  icone: Icons.phone_outlined),
            if (c.note.isNotEmpty)
              LigneInfo('Note', c.note, icone: Icons.sticky_note_2_outlined),
            if (sesVersements.isNotEmpty) ...[
              const SizedBox(height: 10),
              _versementsRecus(context, etat, sesVersements),
            ],
            const SizedBox(height: 6),
            if (achats.isEmpty)
              const Vide('Aucun achat enregistré pour ce revendeur',
                  icone: Icons.receipt_long_outlined)
            else ...[
              const TitreSection('Historique des achats'),
              for (final v in achats) _achat(context, etat, c, v),
            ],
            const SizedBox(height: 8),
            _actions(context, etat, c, achats),
          ],
        ]),
      ),
    );
  }

  Widget _achat(BuildContext context, Etat etat, Client c, Vente v) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark
            ? Colors.white.withValues(alpha: 0.04)
            : Palette.beige,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(
                child: Text(v.reference,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3)),
              ),
              const SizedBox(width: 8),
              // Ce qui reste VRAIMENT dû, versements déduits. L'ancienne
              // étiquette lisait `paye` : elle restait rouge après un
              // versement qui avait pourtant soldé la facture, et le
              // gérant cochait « payé » pour la faire taire.
              Builder(builder: (_) {
                final reste = etat.resteDu(v);
                return Etiquette(
                    reste <= 0
                        ? 'Réglée'
                        : (reste < v.montant
                            ? '${gnfCourt(reste)} à encaisser'
                            : 'À encaisser'),
                    couleur: reste <= 0 ? Palette.vert : Palette.rouge);
              }),
            ]),
            const SizedBox(height: 5),
            Text(
                '${jourMois(v.date)} · ${nb(v.nbAlveoles)} alvéoles '
                '× ${gnf(v.prixAlveole)}',
                style: Theme.of(context).textTheme.bodySmall),
            Text('${nb(v.oeufs)} œufs',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(fontSize: 11)),
            if (v.note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(v.note,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(fontStyle: FontStyle.italic)),
              ),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(gnf(v.montant),
              style:
                  const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: 'Facture PDF',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.picture_as_pdf_rounded, size: 19),
              color: Palette.vert,
              onPressed: () => _facture(context, etat, c, v),
            ),
            if (!etat.estFermier)
              PopupMenuButton<String>(
                tooltip: '',
                icon: const Icon(Icons.more_horiz_rounded, size: 19),
                padding: EdgeInsets.zero,
                onSelected: (choix) => _menuAchat(context, etat, v, choix),
                itemBuilder: (_) => [
                  if (etat.resteDu(v) > 0)
                    const PopupMenuItem(
                      value: 'paiement',
                      child: Text('Encaisser cette facture'),
                    ),
                  const PopupMenuItem(
                    value: 'supprimer',
                    child: Text('Supprimer cet achat'),
                  ),
                ],
              ),
          ]),
        ]),
      ]),
    );
  }

  /// Les versements reçus de ce client, et de quoi en retirer un.
  ///
  /// Sans cette liste, une faute de frappe sur un montant était
  /// définitive : le carnet restait faux et personne ne pouvait voir
  /// pourquoi.
  Widget _versementsRecus(
      BuildContext context, Etat etat, List<Versement> liste) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const TitreSection('Versements reçus'),
      for (final w in liste.take(12))
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(children: [
            Expanded(
              child: Text(
                  '${jourMois(w.date)} · ${gnf(w.montant)} · '
                  '${libelleMoyen(w.moyen)}'
                  '${w.venteId == null ? ' · avance' : ''}',
                  style: Theme.of(context).textTheme.bodySmall),
            ),
            if (!etat.estFermier)
              InkWell(
                onTap: () => _retirerVersement(context, etat, w),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.close_rounded,
                      size: 16, color: Theme.of(context).hintColor),
                ),
              ),
          ]),
        ),
      if (liste.length > 12)
        Text('… et ${liste.length - 12} de plus',
            style: Theme.of(context).textTheme.bodySmall),
    ]);
  }

  Future<void> _retirerVersement(
      BuildContext context, Etat etat, Versement w) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Retirer ce versement ?'),
        content: Text(
            '${gnf(w.montant)} reçus le ${jour(w.date)}. La dette du client '
            'remontera d’autant. À ne faire que si le montant a été mal '
            'saisi.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Retirer')),
        ],
      ),
    );
    if (ok != true) return;
    final erreur = await etat.agir(() => Api.supprimerVersement(w.id));
    if (!context.mounted) return;
    message(context, erreur ?? 'Versement retiré', erreur: erreur != null);
  }

  Widget _actions(
      BuildContext context, Etat etat, Client c, List<Vente> achats) {
    return Wrap(spacing: 8, runSpacing: 8, children: [
      if (!etat.estFermier)
        FilledButton.icon(
          onPressed: () => formulaireVente(context, client: c),
          icon: const Icon(Icons.add_shopping_cart_rounded, size: 18),
          label: const Text('Nouvel achat'),
        ),
      if (!etat.estFermier)
        OutlinedButton.icon(
          onPressed: () => _versement(context, etat, c),
          icon: const Icon(Icons.payments_outlined, size: 18),
          label: const Text('Versement'),
        ),
      if (!etat.estFermier)
        OutlinedButton.icon(
          onPressed: () => _commander(context, etat, c),
          icon: const Icon(Icons.assignment_outlined, size: 18),
          label: const Text('Commander'),
        ),
      if (achats.isNotEmpty)
        OutlinedButton.icon(
          onPressed: () => _releve(context, etat, c, achats),
          icon: const Icon(Icons.description_outlined, size: 18),
          label: const Text('Relevé PDF'),
        ),
      if (!etat.estFermier)
        OutlinedButton.icon(
          onPressed: () => formulaireClient(context, client: c),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Modifier'),
        ),
      if (!etat.estFermier)
        TextButton.icon(
          onPressed: () => _fermerFiche(context, etat, c),
          icon: Icon(
              c.actif ? Icons.archive_outlined : Icons.unarchive_outlined,
              size: 18),
          label: Text(c.actif ? 'Fermer la fiche' : 'Rouvrir la fiche'),
        ),
    ]);
  }

  // ── Les papiers ────────────────────────────────────────────────────
  Future<void> _facture(
      BuildContext context, Etat etat, Client c, Vente v) async {
    final f = etat.ferme(c.fermeId);
    final noms = etat.personnes
        .where((p) => p.id == v.auteurId)
        .map((p) => '${p.prenom} ${p.nom}'.trim())
        .where((n) => n.isNotEmpty);
    try {
      await Facture.vente(
        v: v,
        client: c,
        nomFerme: f?.nom ?? 'IDIAMA Agro',
        villeFerme: f?.ville ?? '',
        vendeur: noms.isEmpty ? 'IDIAMA Agro' : noms.first,
      );
    } catch (e) {
      if (context.mounted) {
        message(context, 'Impossible de produire la facture : $e',
            erreur: true);
      }
    }
  }

  Future<void> _releve(
      BuildContext context, Etat etat, Client c, List<Vente> achats) async {
    final f = etat.ferme(c.fermeId);
    try {
      await Facture.releve(
        client: c,
        ventes: achats,
        nomFerme: f?.nom ?? 'IDIAMA Agro',
        villeFerme: f?.ville ?? '',
        // Le relevé est remis au client : il doit dire ce qui reste
        // dû après ses versements, pas l'état d'une case.
        resteDu: {for (final v in achats) v.id: etat.resteDu(v)},
      );
    } catch (e) {
      if (context.mounted) {
        message(context, 'Impossible de produire le relevé : $e', erreur: true);
      }
    }
  }

  // ── Les changements ────────────────────────────────────────────────
  Future<void> _menuAchat(
      BuildContext context, Etat etat, Vente v, String choix) async {
    if (choix == 'paiement') {
      // Cela inscrit un versement du reste dû, rattaché à la facture :
      // une seule vérité, et la trace de qui a encaissé quoi.
      var recu = 0;
      final erreur = await etat.agir(() async {
        recu = await Api.encaisserFacture(v.id);
      });
      if (!context.mounted) return;
      message(context, erreur ?? '${gnf(recu)} encaissés',
          erreur: erreur != null);
      return;
    }

    final sur = await confirmer(
      context,
      titre: 'Supprimer l’achat ${v.reference} ?',
      texte: 'La recette de ${gnf(v.montant)} qui va avec sera retirée des '
          'comptes de la ferme. Cette action est définitive.',
      ok: 'Supprimer',
      danger: true,
    );
    if (!sur || !context.mounted) return;
    final erreur = await etat.agir(() => Api.supprimerVente(v.id));
    if (!context.mounted) return;
    message(context, erreur ?? 'Achat supprimé', erreur: erreur != null);
  }

  Future<void> _fermerFiche(BuildContext context, Etat etat, Client c) async {
    if (c.actif) {
      final sur = await confirmer(
        context,
        titre: 'Fermer la fiche de ${c.nom} ?',
        texte: 'Ses achats restent enregistrés et ses factures restent '
            'consultables. La fiche disparaît simplement de la liste.',
        ok: 'Fermer la fiche',
      );
      if (!sur || !context.mounted) return;
    }
    final erreur =
        await etat.agir(() => Api.majClient(c.id, {'actif': !c.actif}));
    if (!context.mounted) return;
    message(context, erreur ?? (c.actif ? 'Fiche fermée' : 'Fiche rouverte'),
        erreur: erreur != null);
  }
}
