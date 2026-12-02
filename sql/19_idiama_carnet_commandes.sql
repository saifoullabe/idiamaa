-- =====================================================================
-- IDIAMA AGRO — 19. Le carnet des crédits et les commandes
-- À lancer après 18. Relançable sans risque.
--
-- ⚠ Si l'éditeur SQL affiche un avertissement, répondez « Run without RLS ».
--
-- Demandé le 02/12/2026.
--
-- LE CARNET : CE QUE CHAQUE CLIENT DOIT
--
-- Jusqu'ici une facture était payée ou ne l'était pas, en bloc. Un
-- client qui apportait la moitié de la somme ne pouvait pas être
-- enregistré : le gérant tenait le compte de tête, ou sur un papier.
--
-- Maintenant chaque VERSEMENT s'inscrit — la date, le montant, le
-- moyen, qui l'a reçu — et le reste dû se calcule tout seul.
--
-- UN VERSEMENT N'EST JAMAIS REFUSÉ
--
-- Même règle que pour les ventes dans le fichier 18, et pour la même
-- raison : refuser d'enregistrer de l'argent que le gérant a dans la
-- main serait bien pire que d'afficher un trop-perçu. Si un client
-- verse plus qu'il ne doit, c'est écrit, et le carnet le signale comme
-- une avance.
--
-- LES COMMANDES
--
-- Un client annonce ce qu'il veut et pour quand. La commande attend,
-- elle est préparée, puis livrée — et c'est seulement à la livraison
-- qu'elle devient une facture, donc une recette et une sortie de stock.
-- Tant qu'elle attend, elle ne fausse aucun chiffre : elle sert à
-- savoir ce qui est promis.
--
-- Les lignes A à D du tableau du bas doivent afficher OK.
-- =====================================================================

-- =====================================================================
-- 0. LES FICHIERS PRÉCÉDENTS D'ABORD
-- =====================================================================
do $$
begin
  if to_regclass('public.clients') is null
     or to_regclass('public.ventes') is null then
    raise exception 'Lancez d abord les fichiers sql/01 a sql/18, puis celui-ci.';
  end if;
end $$;

-- =====================================================================
-- A. LES VERSEMENTS
-- Rattachés à une facture quand le client paie une facture précise, ou
-- libres quand il apporte une somme sur son ardoise.
-- =====================================================================
create table if not exists public.versements (
  id           uuid primary key default gen_random_uuid(),
  ferme_id     uuid not null references public.fermes(id) on delete cascade,
  client_id    uuid not null references public.clients(id) on delete cascade,
  -- on delete cascade, et non set null : un versement qui survivait à
  -- sa facture devenait une avance perpétuelle, qui absorbait ensuite
  -- chaque nouvelle dette sans qu'un franc soit rentré.
  vente_id     uuid references public.ventes(id) on delete cascade,
  auteur_id    uuid not null references public.profils(id) on delete cascade,
  role_auteur  text not null default 'gerant',
  date         date not null default current_date,
  montant      bigint not null default 0,
  moyen        text not null default 'especes',
  note         text default '',
  cree_le      timestamptz not null default now()
);

create index if not exists idx_versements_client
  on public.versements(client_id, date desc);
create index if not exists idx_versements_ferme
  on public.versements(ferme_id, date desc);

alter table public.versements enable row level security;

do $$
declare r record;
begin
  for r in select policyname from pg_policies
            where schemaname = 'public' and tablename = 'versements'
  loop
    execute format('drop policy %I on public.versements', r.policyname);
  end loop;
end $$;

create policy ver_lecture on public.versements for select to authenticated
  using (public.ma_ferme_est(ferme_id));
create policy ver_creation on public.versements for insert to authenticated
  with check (public.est_actif() and auteur_id = auth.uid()
              and public.ma_ferme_est(ferme_id)
              and public.mon_role() in ('admin', 'gerant'));
create policy ver_maj on public.versements for update to authenticated
  using (public.est_actif() and public.ma_ferme_est(ferme_id)
         and public.mon_role() in ('admin', 'gerant'))
  with check (public.ma_ferme_est(ferme_id));
create policy ver_suppr on public.versements for delete to authenticated
  using (public.ma_ferme_est(ferme_id)
         and public.mon_role() in ('admin', 'gerant'));

revoke all on public.versements from anon, public;
grant select, insert, update, delete on public.versements to authenticated;

-- Le seul garde-fou : un montant nul ou négatif, et une date à venir,
-- n'ont aucun sens. Jamais de refus sur le MONTANT — voir l'en-tête.
create or replace function public.versement_tenable()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.montant is null or new.montant <= 0 then
    raise exception 'Indiquez le montant versé par le client.';
  end if;
  -- L'horloge d'un téléphone avance parfois d'un jour. On NE REFUSE
  -- PAS : on ramène la date à celle du serveur. Refuser aurait empêché
  -- d'enregistrer de l'argent déjà reçu, ce que l'en-tête interdit.
  if new.date > current_date then new.date := current_date; end if;

  -- Le client doit être de la ferme inscrite, et la facture visée doit
  -- être la sienne : sinon un versement se rangerait dans le carnet de
  -- quelqu'un d'autre.
  if not exists (select 1 from public.clients c
                  where c.id = new.client_id and c.ferme_id = new.ferme_id) then
    raise exception 'Ce client n''appartient pas à cette ferme.';
  end if;
  if new.vente_id is not null
     and not exists (select 1 from public.ventes v
                      where v.id = new.vente_id and v.client_id = new.client_id) then
    raise exception 'Cette facture n''est pas celle de ce client.';
  end if;
  return new;
end $$;

drop trigger if exists trg_versement on public.versements;
create trigger trg_versement
  before insert or update on public.versements
  for each row execute function public.versement_tenable();

revoke all on function public.versement_tenable() from public, anon;

-- =====================================================================
-- B. LE CARNET, CALCULÉ
--
-- Une facture marquée « payée » est soldée : elle sort du calcul, ses
-- versements avec elle. Sans cette règle, une facture réglée comptant
-- puis pointée à la main aurait été déduite deux fois.
--
-- `reste` est borné à zéro et le trop-perçu est rendu à part, dans
-- `avance` : un éleveur ne doit jamais lire une dette négative.
-- =====================================================================
drop function if exists public.carnet_clients(uuid);
drop function if exists public.carnet_client_detail(uuid);

create or replace function public.carnet_clients(p_ferme uuid default null)
returns table (client_id uuid, ferme_id uuid, nom text, telephone text,
               facture bigint, verse bigint, reste bigint, avance bigint,
               factures_ouvertes integer,
               derniere_facture date, dernier_versement date)
language sql
stable
set search_path = public
as $$
  select
    c.id,
    c.ferme_id,
    c.nom,
    c.telephone,
    coalesce(f.montant, 0)::bigint,
    coalesce(v.montant, 0)::bigint,
    greatest(coalesce(f.montant, 0) - coalesce(v.montant, 0), 0)::bigint,
    greatest(coalesce(v.montant, 0) - coalesce(f.montant, 0), 0)::bigint,
    coalesce(f.nb, 0)::integer,
    f.derniere,
    v.derniere
  from public.clients c
  left join lateral (
    select sum(x.montant) as montant, count(*) as nb, max(x.date) as derniere
      from public.ventes x
     where x.client_id = c.id and not x.paye
  ) f on true
  left join lateral (
    select sum(x.montant) as montant, max(x.date) as derniere
      from public.versements x
     where x.client_id = c.id
       and (x.vente_id is null
            or exists (select 1 from public.ventes y
                        where y.id = x.vente_id and not y.paye))
  ) v on true
  where (p_ferme is null or c.ferme_id = p_ferme)
    and (coalesce(f.montant, 0) > 0 or coalesce(v.montant, 0) > 0)
  order by greatest(coalesce(f.montant, 0) - coalesce(v.montant, 0), 0) desc,
           c.nom;
$$;

-- Le détail d'un client : facture par facture, ce qui reste dû.
create or replace function public.carnet_client_detail(p_client uuid)
returns table (vente_id uuid, reference text, date date, montant bigint,
               verse bigint, reste bigint, paye boolean)
language sql
stable
set search_path = public
as $$
  select
    x.id,
    x.reference,
    x.date,
    x.montant::bigint,
    coalesce(p.montant, 0)::bigint,
    case when x.paye then 0::bigint
         else greatest(x.montant - coalesce(p.montant, 0), 0)::bigint end,
    x.paye
  from public.ventes x
  left join lateral (
    select sum(w.montant) as montant from public.versements w
     where w.vente_id = x.id
  ) p on true
  where x.client_id = p_client
  order by x.date desc, x.reference desc;
$$;

revoke all on function public.carnet_clients(uuid) from public, anon;
revoke all on function public.carnet_client_detail(uuid) from public, anon;
grant execute on function public.carnet_clients(uuid) to authenticated;
grant execute on function public.carnet_client_detail(uuid) to authenticated;

-- =====================================================================
-- B bis. ENCAISSER UNE FACTURE
--
-- Avant, l'écran proposait « Marquer comme payé », qui écrivait
-- directement `ventes.paye`. C'était une seconde vérité à côté des
-- versements, et elle faussait tout : un client soldait son ardoise par
-- un versement, la pastille de la fiche restait rouge — elle lisait
-- `paye` — le gérant cochait « payé » pour faire partir le rouge, et le
-- versement, n'étant plus rattaché à rien, devenait une AVANCE. Cette
-- avance absorbait ensuite chaque nouvelle facture : l'écran affichait
-- « tout est payé » sur une ferme à qui on devait encore de l'argent.
--
-- Maintenant, encaisser inscrit un VERSEMENT du reste dû, rattaché à la
-- facture. Un seul geste, une seule vérité, et la trace de qui a
-- encaissé quoi, quand.
-- =====================================================================
create or replace function public.encaisser_facture(
  p_vente uuid,
  p_moyen text default 'especes',
  p_jour  date default current_date)
returns bigint language plpgsql security definer
set search_path = public as $$
declare
  v     public.ventes%rowtype;
  deja  bigint;
  reste bigint;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if coalesce(public.mon_role(), 'aucun') not in ('admin', 'gerant') then
    raise exception 'Seuls le gérant et l''administrateur encaissent une facture';
  end if;

  select * into v from public.ventes where id = p_vente;
  if v.id is null then raise exception 'Facture introuvable'; end if;
  if not public.ma_ferme_est(v.ferme_id) then
    raise exception 'Cette facture n''est pas celle de votre ferme';
  end if;

  select coalesce(sum(w.montant), 0) into deja
    from public.versements w where w.vente_id = p_vente;

  reste := v.montant - deja;
  if v.paye or reste <= 0 then
    raise exception 'Cette facture est déjà réglée.';
  end if;

  insert into public.versements
    (ferme_id, client_id, vente_id, auteur_id, role_auteur, date, montant,
     moyen, note)
  values (v.ferme_id, v.client_id, p_vente, auth.uid(),
          coalesce(public.mon_role(), 'gerant'), p_jour, reste,
          coalesce(p_moyen, 'especes'), 'Solde de la facture ' || v.reference);

  return reste;
end $$;

revoke all on function public.encaisser_facture(uuid, text, date) from public, anon;
grant execute on function public.encaisser_facture(uuid, text, date) to authenticated;

-- =====================================================================
-- B ter. VERSER UNE SOMME, RÉPARTIE SUR LES FACTURES
--
-- Le client apporte 500 000 et doit trois factures : la somme se pose
-- sur la plus ancienne d'abord, puis sur la suivante. Fait depuis le
-- téléphone, cela aurait demandé plusieurs envois — et un réseau qui
-- coupe au milieu aurait laissé la répartition à moitié faite.
-- Ici, tout part ensemble ou rien ne part.
--
-- Ce qui dépasse les factures ouvertes reste en AVANCE, sans facture :
-- c'est un vrai acompte, et il paiera la prochaine.
-- =====================================================================
create or replace function public.verser(
  p_client  uuid,
  p_montant bigint,
  p_moyen   text default 'especes',
  p_jour    date default current_date,
  p_note    text default '')
returns bigint language plpgsql security definer
set search_path = public as $$
declare
  cli   public.clients%rowtype;
  r     record;
  reste bigint;
  part  bigint;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if coalesce(public.mon_role(), 'aucun') not in ('admin', 'gerant') then
    raise exception 'Seuls le gérant et l''administrateur inscrivent un versement';
  end if;

  select * into cli from public.clients where id = p_client;
  if cli.id is null then raise exception 'Client introuvable'; end if;
  if not public.ma_ferme_est(cli.ferme_id) then
    raise exception 'Ce client n''est pas celui de votre ferme';
  end if;
  if p_montant is null or p_montant <= 0 then
    raise exception 'Indiquez le montant versé par le client.';
  end if;
  if p_jour > current_date then
    raise exception 'On ne peut pas enregistrer un versement à une date à venir.';
  end if;

  reste := p_montant;

  -- La plus ancienne facture d'abord : c'est l'usage, et c'est celle
  -- que le client croit payer.
  for r in
    select d.vente_id, d.reste
      from public.carnet_client_detail(p_client) d
     where d.reste > 0
     order by d.date, d.reference
  loop
    exit when reste <= 0;
    part := least(reste, r.reste);
    insert into public.versements
      (ferme_id, client_id, vente_id, auteur_id, role_auteur, date, montant,
       moyen, note)
    values (cli.ferme_id, p_client, r.vente_id, auth.uid(),
            coalesce(public.mon_role(), 'gerant'), p_jour, part,
            coalesce(p_moyen, 'especes'), coalesce(p_note, ''));
    reste := reste - part;
  end loop;

  -- Le reliquat : une vraie avance, qui paiera la prochaine facture.
  if reste > 0 then
    insert into public.versements
      (ferme_id, client_id, vente_id, auteur_id, role_auteur, date, montant,
       moyen, note)
    values (cli.ferme_id, p_client, null, auth.uid(),
            coalesce(public.mon_role(), 'gerant'), p_jour, reste,
            coalesce(p_moyen, 'especes'),
            case when coalesce(p_note, '') = '' then 'Avance' else p_note end);
  end if;

  return p_montant;
end $$;

revoke all on function public.verser(uuid, bigint, text, date, text) from public, anon;
grant execute on function public.verser(uuid, bigint, text, date, text) to authenticated;

-- =====================================================================
-- C. LES COMMANDES
-- Tant qu'elle attend, une commande ne compte NULLE PART : ni dans les
-- recettes, ni dans le stock. Elle dit seulement ce qui est promis.
-- =====================================================================
create sequence if not exists public.commande_numero start 1;

create table if not exists public.commandes (
  id             uuid primary key default gen_random_uuid(),
  ferme_id       uuid not null references public.fermes(id) on delete cascade,
  client_id      uuid not null references public.clients(id) on delete cascade,
  auteur_id      uuid not null references public.profils(id) on delete cascade,
  role_auteur    text not null default 'gerant',
  reference      text not null default
                   ('CM-' || to_char(now(), 'YYYY') || '-'
                    || lpad(nextval('public.commande_numero')::text, 5, '0')),
  date           date not null default current_date,
  date_livraison date,
  nb_alveoles    integer not null default 0,
  prix_alveole   bigint not null default 0,
  montant        bigint not null default 0,
  statut         text not null default 'attente',
  vente_id       uuid references public.ventes(id) on delete set null,
  note           text default '',
  cree_le        timestamptz not null default now()
);

create index if not exists idx_commandes_ferme
  on public.commandes(ferme_id, date_livraison);
create index if not exists idx_commandes_client
  on public.commandes(client_id, date desc);

alter table public.commandes enable row level security;

do $$
declare r record;
begin
  for r in select policyname from pg_policies
            where schemaname = 'public' and tablename = 'commandes'
  loop
    execute format('drop policy %I on public.commandes', r.policyname);
  end loop;
end $$;

create policy cmd_lecture on public.commandes for select to authenticated
  using (public.ma_ferme_est(ferme_id));
create policy cmd_creation on public.commandes for insert to authenticated
  with check (public.est_actif() and auteur_id = auth.uid()
              and public.ma_ferme_est(ferme_id)
              and public.mon_role() in ('admin', 'gerant'));
create policy cmd_maj on public.commandes for update to authenticated
  using (public.est_actif() and public.ma_ferme_est(ferme_id)
         and public.mon_role() in ('admin', 'gerant'))
  with check (public.ma_ferme_est(ferme_id));
create policy cmd_suppr on public.commandes for delete to authenticated
  using (public.ma_ferme_est(ferme_id)
         and public.mon_role() in ('admin', 'gerant'));

revoke all on public.commandes from anon, public;
grant select, insert, update, delete on public.commandes to authenticated;
grant usage, select on sequence public.commande_numero to authenticated;

create or replace function public.commande_tenable()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.nb_alveoles is null or new.nb_alveoles <= 0 then
    raise exception 'Indiquez combien d''alvéoles le client commande.';
  end if;
  if new.prix_alveole is null or new.prix_alveole <= 0 then
    raise exception 'Indiquez le prix convenu de l''alvéole.';
  end if;
  if new.statut not in ('attente', 'prete', 'livree', 'annulee') then
    raise exception 'État de commande inconnu : %', new.statut;
  end if;
  -- Une commande livrée a produit une facture : la remettre en attente
  -- en ferait produire une seconde.
  if tg_op = 'UPDATE' and old.statut = 'livree' and new.statut <> 'livree' then
    raise exception 'Cette commande a déjà été livrée : son état ne change plus. Supprimez plutôt sa facture.';
  end if;
  if not exists (select 1 from public.clients c
                  where c.id = new.client_id and c.ferme_id = new.ferme_id) then
    raise exception 'Ce client n''appartient pas à cette ferme.';
  end if;
  -- Le montant se recalcule toujours, pour qu'il ne puisse pas mentir
  -- sur une facture : un montant tapé à la main aurait fini par ne plus
  -- correspondre au nombre d'alvéoles.
  new.montant := new.nb_alveoles::bigint * new.prix_alveole;
  return new;
end $$;

drop trigger if exists trg_commande on public.commandes;
create trigger trg_commande
  before insert or update on public.commandes
  for each row execute function public.commande_tenable();

revoke all on function public.commande_tenable() from public, anon;

-- =====================================================================
-- D. LIVRER UNE COMMANDE
--
-- C'est ici — et seulement ici — qu'une commande devient de l'argent :
-- la facture, la recette et la sortie de stock partent ensemble, par la
-- même porte que n'importe quelle vente. Rien n'est recopié : si la
-- règle des ventes change un jour, la livraison suit.
-- =====================================================================
create or replace function public.livrer_commande(
  p_commande uuid,
  p_paye     boolean default true,
  p_jour     date default current_date)
returns text language plpgsql security definer
set search_path = public as $$
declare
  c   public.commandes%rowtype;
  ref text;
  idv uuid;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if coalesce(public.mon_role(), 'aucun') not in ('admin', 'gerant') then
    raise exception 'Seuls le gérant et l''administrateur livrent une commande';
  end if;

  select * into c from public.commandes where id = p_commande;
  if c.id is null then raise exception 'Commande introuvable'; end if;
  if not public.ma_ferme_est(c.ferme_id) then
    raise exception 'Cette commande n''est pas celle de votre ferme';
  end if;
  if c.statut = 'annulee' then
    raise exception 'Cette commande a été annulée.';
  end if;

  -- La transition EST la garde, et elle passe AVANT l'argent : lire le
  -- statut puis l'écrire laissait deux téléphones — ou deux doigts —
  -- facturer deux fois la même commande, avec deux recettes et deux
  -- sorties de stock. Ici, la seconde tentative ne touche aucune ligne
  -- et s'arrête net, avant la moindre écriture d'argent.
  update public.commandes
     set statut = 'livree'
   where id = p_commande and statut in ('attente', 'prete');

  if not found then
    raise exception 'Cette commande a déjà été livrée.';
  end if;

  select v.reference into ref
    from public.enregistrer_vente(c.client_id, p_jour, c.nb_alveoles,
                                  c.prix_alveole, coalesce(p_paye, true),
                                  'Commande ' || c.reference) v;

  -- La référence est unique (sql/06 : une séquence la fabrique), mais on
  -- prend la plus récente par prudence, et on refuse le silence.
  select x.id into idv from public.ventes x
   where x.reference = ref order by x.cree_le desc limit 1;
  if idv is null then
    raise exception 'La facture n''a pas pu être retrouvée. Rien n''a été livré.';
  end if;

  update public.commandes set vente_id = idv where id = p_commande;

  return ref;
end $$;

revoke all on function public.livrer_commande(uuid, boolean, date) from public, anon;
grant execute on function public.livrer_commande(uuid, boolean, date) to authenticated;

-- =====================================================================
-- CONTRÔLE
-- =====================================================================
create or replace function public.idiama_controle_19()
returns table (verification text, resultat text)
language plpgsql security definer
set search_path = public, extensions as $$
declare
  n    integer;
  gros bigint;
begin
  verification := 'A. Le carnet des versements existe';
  begin
    resultat := case when to_regclass('public.versements') is not null
                then 'OK' else 'ECHEC' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'A. Un visiteur sans compte n y touche pas';
  begin
    resultat := case when not exists (
        select 1 from information_schema.role_table_grants
         where table_schema = 'public'
           and table_name in ('versements', 'commandes')
           and grantee in ('anon', 'PUBLIC'))
      then 'OK' else 'ECHEC — le role anon lit ou ecrit le carnet' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'A. Chaque ferme ne voit que son carnet';
  begin
    select count(distinct tablename) into n from pg_policies
     where schemaname = 'public'
       and tablename in ('versements', 'commandes')
       and qual like '%ma_ferme_est%';
    resultat := case when n = 2 then 'OK'
                else 'ECHEC — ' || n::text || ' table(s) fermee(s) sur 2' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'A. Seul le gerant inscrit un versement';
  begin
    resultat := case when exists (
        select 1 from pg_policies
         where schemaname = 'public' and tablename = 'versements'
           and cmd = 'INSERT' and with_check like '%mon_role%')
      then 'OK' else 'ECHEC — un fermier pourrait solder une ardoise' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  -- Un versement ne doit JAMAIS etre refuse sur son montant : le gerant
  -- a l'argent dans la main.
  verification := 'A. Un versement n est jamais refuse sur son montant';
  begin
    resultat := case when exists (
        select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
         where s.nspname = 'public' and p.proname = 'versement_tenable'
           and pg_get_functiondef(p.oid) not like '%reste%du%')
      then 'OK — seuls un montant nul et une date a venir sont refuses'
      else 'ECHEC — un versement pourrait etre bloque' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'B. Le carnet se calcule';
  begin
    select count(*) into n from public.carnet_clients();
    resultat := 'OK — ' || n::text || ' client(s) avec une ardoise ouverte';
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'B. Aucune dette negative n est affichee';
  begin
    select count(*) into n from public.carnet_clients() x where x.reste < 0;
    resultat := case when n = 0 then 'OK'
                else 'ECHEC — ' || n::text || ' client(s) en dette negative' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'B. Le detail facture par facture se calcule';
  begin
    perform * from public.carnet_client_detail(
      (select id from public.clients limit 1));
    resultat := 'OK';
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'B. L application a le droit de lire le carnet';
  begin
    resultat := case when
        has_function_privilege('authenticated', 'public.carnet_clients(uuid)', 'execute')
    and has_function_privilege('authenticated', 'public.carnet_client_detail(uuid)', 'execute')
    and not has_function_privilege('anon', 'public.carnet_clients(uuid)', 'execute')
      then 'OK' else 'ECHEC — droit manquant ou de trop' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'B. Encaisser inscrit un versement, et ne coche rien';
  begin
    resultat := case when
        to_regprocedure('public.encaisser_facture(uuid,text,date)') is not null
    and exists (
        select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
         where s.nspname = 'public' and p.proname = 'encaisser_facture'
           and pg_get_functiondef(p.oid) like '%insert into public.versements%'
           and pg_get_functiondef(p.oid) not like '%update public.ventes%')
      then 'OK' else 'ECHEC — une seconde verite sur le paiement' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'B. Un versement ne survit pas a sa facture';
  begin
    resultat := case when exists (
        select 1 from information_schema.referential_constraints rc
          join information_schema.key_column_usage k
            on k.constraint_name = rc.constraint_name
         where k.table_schema = 'public' and k.table_name = 'versements'
           and k.column_name = 'vente_id' and rc.delete_rule = 'CASCADE')
      then 'OK' else 'ECHEC — il deviendrait une avance perpetuelle' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'INFO. Avances a verifier';
  begin
    select count(*) into n from public.carnet_clients() x where x.avance > 0;
    resultat := case when n = 0 then 'aucune'
                else n::text || ' — un client a verse plus que ses factures '
                     || 'ouvertes ; verifiez qu une facture n a pas ete '
                     || 'marquee payee apres coup' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'B. Un versement se repartit sur les factures';
  begin
    resultat := case when
        to_regprocedure('public.verser(uuid,bigint,text,date,text)') is not null
    and exists (
        select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
         where s.nspname = 'public' and p.proname = 'verser'
           and pg_get_functiondef(p.oid) like '%carnet_client_detail%')
      then 'OK — la plus ancienne facture d abord' else 'ECHEC' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'C. Le registre des commandes existe';
  begin
    resultat := case when to_regclass('public.commandes') is not null
                then 'OK' else 'ECHEC' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'C. Le montant d une commande ne peut pas mentir';
  begin
    resultat := case when exists (
        select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
         where s.nspname = 'public' and p.proname = 'commande_tenable'
           and pg_get_functiondef(p.oid) like '%new.montant :=%')
      then 'OK — il est recalcule a chaque ecriture' else 'ECHEC' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'C. Une commande qui attend ne compte dans aucune recette';
  begin
    -- Le lien réel, et non un texte : une commande qui attend ne porte
    -- aucune facture, et aucune commande livrée n'en manque.
    select count(*) into n from public.commandes c
     where (c.statut in ('attente', 'prete') and c.vente_id is not null)
        or (c.statut = 'livree' and c.vente_id is null);
    resultat := case when n = 0 then 'OK'
                else 'ECHEC — ' || n::text || ' commande(s) mal reliees' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'D. Livrer passe par la porte des ventes';
  begin
    resultat := case when exists (
        select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
         where s.nspname = 'public' and p.proname = 'livrer_commande'
           and pg_get_functiondef(p.oid) like '%enregistrer_vente%')
      then 'OK — facture, recette et stock partent ensemble' else 'ECHEC' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'D. Livrer deux fois la meme commande est refuse';
  begin
    resultat := case when exists (
        select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
         where s.nspname = 'public' and p.proname = 'livrer_commande'
           and pg_get_functiondef(p.oid) like '%statut in (''attente'', ''prete'')%')
      then 'OK — la transition de statut fait la garde, avant l argent'
      else 'ECHEC — une commande pourrait etre facturee deux fois' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'D. Livrer est refuse a un inconnu';
  begin
    perform public.livrer_commande('00000000-0000-0000-0000-000000000000');
    resultat := 'ECHEC — la fonction a laisse passer';
  exception when others then
    resultat := case when sqlerrm = 'Connexion requise'
                      or sqlerrm like '%gérant%'
                then 'OK' else 'ECHEC — ' || sqlerrm end;
  end;
  return next;

  verification := 'INFO. Argent du par les clients';
  begin
    select coalesce(sum(x.reste), 0)::bigint into gros
      from public.carnet_clients() x;
    resultat := case when gros = 0 then 'aucune ardoise ouverte'
                else gros::text || ' GNF a recouvrer' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'INFO. Commandes qui attendent';
  begin
    select count(*) into n from public.commandes
     where statut in ('attente', 'prete');
    resultat := case when n = 0 then 'aucune'
                else n::text || ' — visibles dans l onglet Clients' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

end $$;

revoke all on function public.idiama_controle_19() from public, anon, authenticated;

notify pgrst, 'reload schema';

select * from public.idiama_controle_19();
