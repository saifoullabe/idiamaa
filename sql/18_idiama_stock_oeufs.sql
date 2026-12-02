-- =====================================================================
-- IDIAMA AGRO — 18. Le stock d'alvéoles
-- À lancer après 17. Relançable sans risque.
--
-- ⚠ Si l'éditeur SQL affiche un avertissement, répondez « Run without RLS ».
--
-- Demandé le 02/12/2026.
--
-- CE QU'ON VEUT
--
-- Chaque jour on note les alvéoles ramassées : elles entrent au stock.
-- Dès qu'on revend, le stock diminue tout seul. Rien à saisir deux
-- fois, rien à tenir à la main.
--
-- POURQUOI LE STOCK N'EST PAS UN NOMBRE RANGÉ QUELQUE PART
--
-- Un stock gardé comme un nombre dérive : il suffit qu'une facture soit
-- modifiée, qu'une saisie soit rejetée après coup, ou qu'un
-- enregistrement parte deux fois sur un réseau qui coupe, pour que le
-- chiffre affiché cesse de correspondre au poulailler. Et personne ne
-- s'en aperçoit avant l'inventaire.
--
-- Ici le stock est RECALCULÉ à chaque fois, depuis ce qui est déjà
-- écrit :
--
--   stock = alvéoles ramassées − alvéoles vendues − alvéoles sorties
--
-- Il ne peut donc jamais se désynchroniser. Modifier une facture, en
-- supprimer une, rejeter une saisie : le stock suit, sans rien faire.
--
-- CE QUI ENTRE, CE QUI SORT
--
--   entre  : les ramassages saisis dans Production, et le stock de
--            départ déclaré une fois par ferme ;
--   sort   : les ventes aux clients, et les SORTIES (casse,
--            consommation de la ferme, don, couvoir).
--
-- Sans les sorties, le stock serait faux dès le premier plateau cassé.
-- Sans le stock de départ, il resterait négatif pour toujours dans une
-- ferme qui avait déjà des alvéoles en magasin le jour de
-- l'installation.
--
-- UNE VENTE N'EST JAMAIS REFUSÉE
--
-- Le stock SUIT les ventes, il ne les autorise pas. Voir la partie C :
-- un encaissement bloqué coûterait bien plus cher qu'un stock affiché
-- en négatif.
--
-- LE RAMASSAGE DU JOUR COMPTE AVANT D'ÊTRE VALIDÉ
--
-- Le fermier ramasse le matin, le gérant valide quand il peut, et la
-- vente se fait l'après-midi. Attendre la validation aurait affiché un
-- stock vide alors que les plateaux sont là, et aurait refusé une vraie
-- vente. Le stock compte donc les deux, et l'écran dit ce qui attend
-- encore la validation.
--
-- Les lignes A à D du tableau du bas doivent afficher OK.
-- =====================================================================

-- =====================================================================
-- 0. LES FICHIERS PRÉCÉDENTS D'ABORD
-- =====================================================================
do $$
begin
  if to_regclass('public.ventes') is null
     or to_regclass('public.productions') is null then
    raise exception 'Lancez d abord les fichiers sql/01 a sql/17, puis celui-ci.';
  end if;
end $$;

-- =====================================================================
-- A. LES SORTIES QUI NE SONT PAS DES VENTES
-- Casse, œufs mangés à la ferme, dons, œufs mis à couver. Sans cela, le
-- stock ne retombe jamais juste et le gérant finit par ne plus le
-- regarder.
-- =====================================================================
-- Le stock de départ, déclaré une fois par ferme : voir la partie D.
-- Les colonnes sont ajoutées ICI, avant les fonctions qui les lisent —
-- le corps d'une fonction « language sql » est vérifié dès sa création.
alter table public.fermes
  add column if not exists stock_oeufs_depart     integer not null default 0,
  add column if not exists stock_oeufs_depart_le  date;

create table if not exists public.sorties_oeufs (
  id           uuid primary key default gen_random_uuid(),
  ferme_id     uuid not null references public.fermes(id) on delete cascade,
  auteur_id    uuid not null references public.profils(id) on delete cascade,
  role_auteur  text not null default 'gerant',
  date         date not null default current_date,
  nb_alveoles  integer not null default 0,
  motif        text not null default 'casse',
  note         text default '',
  cree_le      timestamptz not null default now()
);

create index if not exists idx_sorties_oeufs_ferme
  on public.sorties_oeufs(ferme_id, date desc);

alter table public.sorties_oeufs enable row level security;

do $$
declare r record;
begin
  for r in select policyname from pg_policies
            where schemaname = 'public' and tablename = 'sorties_oeufs'
  loop
    execute format('drop policy %I on public.sorties_oeufs', r.policyname);
  end loop;
end $$;

create policy so_lecture on public.sorties_oeufs for select to authenticated
  using (public.ma_ferme_est(ferme_id));
create policy so_creation on public.sorties_oeufs for insert to authenticated
  with check (public.est_actif() and auteur_id = auth.uid()
              and public.ma_ferme_est(ferme_id));
create policy so_maj on public.sorties_oeufs for update to authenticated
  using (public.est_actif() and public.ma_ferme_est(ferme_id)
         and public.mon_role() in ('admin', 'gerant'))
  with check (public.ma_ferme_est(ferme_id));
create policy so_suppr on public.sorties_oeufs for delete to authenticated
  using (public.ma_ferme_est(ferme_id)
         and public.mon_role() in ('admin', 'gerant'));

revoke all on public.sorties_oeufs from anon, public;
grant select, insert, update, delete on public.sorties_oeufs to authenticated;

-- =====================================================================
-- B. LE STOCK, RECALCULÉ
--
-- Six nombres, arrêtés à la fin de la journée demandée :
--   ramasse          — alvéoles ramassées et validées ;
--   ramasse_attente  — ramassées, pas encore validées ;
--   vendu            — alvéoles facturées aux clients ;
--   sorti            — casse, consommation, dons, couvoir ;
--   reste            — ce qu'il y a dans le magasin, attente comprise ;
--   reste_valide     — ce qui est certain, sans l'attente.
--
-- SECURITY INVOKER (le défaut) : chacun ne voit que sa ferme, comme
-- partout ailleurs.
-- =====================================================================
drop function if exists public.stock_oeufs(uuid, date);
drop function if exists public.stock_oeufs_entre(date, date, uuid);

create or replace function public.stock_oeufs(
  p_ferme uuid default null,
  p_jour  date default current_date)
returns table (ramasse bigint, ramasse_attente bigint, vendu bigint,
               sorti bigint, reste bigint, reste_valide bigint)
language sql
stable
set search_path = public
as $$
  with e as (
    select
      coalesce(sum(p.nb_alveoles) filter (where p.statut = 'valide'), 0)::bigint as ok,
      coalesce(sum(p.nb_alveoles) filter (where p.statut not in ('valide', 'rejete')), 0)::bigint as att
    from public.productions p
    where p.date <= p_jour
      and (p_ferme is null or p.ferme_id = p_ferme)
  ),
  v as (
    select coalesce(sum(x.nb_alveoles), 0)::bigint as n
    from public.ventes x
    where x.date <= p_jour
      and (p_ferme is null or x.ferme_id = p_ferme)
  ),
  s as (
    select coalesce(sum(x.nb_alveoles), 0)::bigint as n
    from public.sorties_oeufs x
    where x.date <= p_jour
      and (p_ferme is null or x.ferme_id = p_ferme)
  ),
  -- Les alvéoles déjà en magasin le jour de l'installation : sans elles
  -- le stock resterait négatif pour toujours. Voir la partie D.
  dep as (
    select coalesce(sum(f.stock_oeufs_depart), 0)::bigint as n
    from public.fermes f
    where f.stock_oeufs_depart_le is not null
      and f.stock_oeufs_depart_le <= p_jour
      and (p_ferme is null or f.id = p_ferme)
  )
  select e.ok, e.att, v.n, s.n,
         (dep.n + e.ok + e.att - v.n - s.n)::bigint,
         (dep.n + e.ok - v.n - s.n)::bigint
    from e, v, s, dep;
$$;

-- Le détail d'une période : ce qui est entré, ce qui est sorti, et le
-- stock au premier et au dernier jour. C'est ce que lisent les écrans
-- « jour / semaine / mois / année ».
-- p_fin est EXCLUE, comme partout ailleurs dans ce dépôt.
create or replace function public.stock_oeufs_entre(
  p_debut date,
  p_fin   date,
  p_ferme uuid default null)
returns table (ramasse bigint, ramasse_attente bigint, vendu bigint,
               sorti bigint, montant_vendu bigint,
               reste_debut bigint, reste_fin bigint)
language sql
stable
set search_path = public
as $$
  with e as (
    select
      coalesce(sum(p.nb_alveoles) filter (where p.statut = 'valide'), 0)::bigint as ok,
      coalesce(sum(p.nb_alveoles) filter (where p.statut not in ('valide', 'rejete')), 0)::bigint as att
    from public.productions p
    where p.date >= p_debut and p.date < p_fin
      and (p_ferme is null or p.ferme_id = p_ferme)
  ),
  v as (
    select coalesce(sum(x.nb_alveoles), 0)::bigint as n,
           coalesce(sum(x.montant), 0)::bigint as m
    from public.ventes x
    where x.date >= p_debut and x.date < p_fin
      and (p_ferme is null or x.ferme_id = p_ferme)
  ),
  s as (
    select coalesce(sum(x.nb_alveoles), 0)::bigint as n
    from public.sorties_oeufs x
    where x.date >= p_debut and x.date < p_fin
      and (p_ferme is null or x.ferme_id = p_ferme)
  )
  select e.ok, e.att, v.n, s.n, v.m,
         (select d.reste from public.stock_oeufs(p_ferme, p_debut - 1) d),
         (select f.reste from public.stock_oeufs(p_ferme, p_fin - 1) f)
    from e, v, s;
$$;

revoke all on function public.stock_oeufs(uuid, date) from public, anon;
revoke all on function public.stock_oeufs_entre(date, date, uuid) from public, anon;
grant execute on function public.stock_oeufs(uuid, date) to authenticated;
grant execute on function public.stock_oeufs_entre(date, date, uuid) to authenticated;

-- =====================================================================
-- C. LE STOCK SUIT LES VENTES — IL NE LES REFUSE PAS
--
-- Une première version posait un verrou sur `public.ventes` : vendre
-- plus d'alvéoles qu'il n'y en avait était refusé. C'était une faute,
-- et il faut dire laquelle, pour que personne ne la repose un jour.
--
-- `public.ventes` porte l'ARGENT. Le déclencheur s'y serait exécuté à
-- chaque écriture, y compris celle du bouton « Payé », qui ne touche
-- pourtant ni la quantité ni la date. Dans toute ferme dont le stock
-- d'un jour passé était négatif — le cas NORMAL d'une ferme qui avait
-- déjà des alvéoles en magasin le jour de l'installation, ou qui a
-- sauté des ramassages — le gérant aurait encaissé l'argent du client
-- et n'aurait pas pu marquer la facture payée. Ni enregistrer la vente
-- suivante.
--
-- Un encaissement bloqué coûte infiniment plus cher qu'un stock
-- affiché en négatif. Et le propriétaire a demandé que le stock SUIVE
-- les ventes, pas que l'application lui dise ce qu'il a le droit de
-- vendre : il est devant son client, il sait mieux que nous ce qu'il a
-- dans son magasin.
--
-- Donc : la vente n'est jamais refusée. Un stock négatif est AFFICHÉ
-- comme tel, avec ce qu'il faut faire — saisir les ramassages manquants,
-- ou déclarer le stock de départ (partie D).
--
-- Reste le garde-fou qui, lui, ne risque rien : sur NOTRE table de
-- mouvements, un nombre négatif ou une date à venir n'ont aucun sens.
-- =====================================================================
drop trigger if exists trg_vente_stock on public.ventes;
drop function if exists public.sortie_oeufs_tenable();

create or replace function public.mouvement_oeufs_tenable()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.nb_alveoles is null or new.nb_alveoles <= 0 then
    raise exception 'Indiquez un nombre d''alvéoles supérieur à zéro.';
  end if;
  if new.date > current_date then
    raise exception 'On ne peut pas enregistrer une sortie à une date à venir.';
  end if;
  return new;
end $$;

drop trigger if exists trg_sortie_oeufs on public.sorties_oeufs;
create trigger trg_sortie_oeufs
  before insert or update on public.sorties_oeufs
  for each row execute function public.mouvement_oeufs_tenable();

revoke all on function public.mouvement_oeufs_tenable() from public, anon;

-- =====================================================================
-- D. LE STOCK DE DÉPART
--
-- La vraie cause d'un stock négatif : la ferme avait déjà des alvéoles
-- en magasin le jour où l'application a été installée, et aucun
-- ramassage ne les porte. Sans ce nombre, le stock reste faux pour
-- toujours et il n'y a aucun moyen de le rattraper — sauf inventer de
-- faux ramassages, ce qui fausserait le pourcentage de ponte.
-- =====================================================================
create or replace function public.poser_stock_depart(
  p_ferme  uuid,
  p_nombre integer,
  p_jour   date default current_date)
returns integer language plpgsql security definer
set search_path = public as $$
declare moi public.profils%rowtype;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  select * into moi from public.profils where id = auth.uid();
  if moi.id is null then raise exception 'Connexion requise'; end if;
  if moi.suspendu then raise exception 'Votre compte est suspendu'; end if;
  if moi.role not in ('admin', 'gerant') then
    raise exception 'Seul votre gérant peut déclarer le stock de départ.';
  end if;
  if moi.role <> 'admin' and p_ferme is distinct from moi.ferme_id then
    raise exception 'Cette ferme n''est pas la vôtre';
  end if;
  if p_nombre is null or p_nombre < 0 then
    raise exception 'Indiquez le nombre d''alvéoles déjà en magasin';
  end if;
  if p_nombre > 1000000 then
    raise exception 'Nombre invraisemblable : vérifiez votre saisie';
  end if;
  if p_jour > current_date then
    raise exception 'La date du comptage ne peut pas être à venir';
  end if;

  update public.fermes
     set stock_oeufs_depart    = p_nombre,
         stock_oeufs_depart_le = p_jour
   where id = p_ferme;

  return p_nombre;
end $$;

revoke all on function public.poser_stock_depart(uuid, integer, date) from public, anon;
grant execute on function public.poser_stock_depart(uuid, integer, date) to authenticated;

-- =====================================================================
-- CONTRÔLE
-- Chaque vérification dans son propre bloc : une erreur tardive
-- jetterait toutes les lignes déjà rendues.
-- =====================================================================
create or replace function public.idiama_controle_18()
returns table (verification text, resultat text)
language plpgsql security definer
set search_path = public, extensions as $$
declare
  n    integer;
  r    record;
begin
  verification := 'A. Le registre des sorties existe';
  begin
    resultat := case when to_regclass('public.sorties_oeufs') is not null
                then 'OK' else 'ECHEC' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'A. Un visiteur sans compte n y touche pas';
  begin
    resultat := case when not exists (
        select 1 from information_schema.role_table_grants
         where table_schema = 'public' and table_name = 'sorties_oeufs'
           and grantee in ('anon', 'PUBLIC'))
      then 'OK' else 'ECHEC — le role anon lit ou ecrit les sorties' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'A. Chaque ferme ne voit que ses sorties';
  begin
    select count(*) into n from pg_policies
     where schemaname = 'public' and tablename = 'sorties_oeufs'
       and qual like '%ma_ferme_est%';
    resultat := case when n >= 1 then 'OK'
                else 'ECHEC — la table est ouverte a toutes les fermes' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'B. Le stock se calcule';
  begin
    select * into r from public.stock_oeufs();
    resultat := 'OK — ' || r.reste::text || ' alveoles en stock ('
                || r.ramasse::text || ' ramassees, ' || r.vendu::text
                || ' vendues, ' || r.sorti::text || ' sorties, '
                || r.ramasse_attente::text || ' en attente de validation)';
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'B. Le detail d une periode se calcule';
  begin
    select * into r
      from public.stock_oeufs_entre(date_trunc('month', current_date)::date,
                                    (date_trunc('month', current_date)
                                     + interval '1 month')::date);
    resultat := 'OK — ce mois-ci : ' || r.ramasse::text || ' ramassees, '
                || r.vendu::text || ' vendues, reste ' || r.reste_fin::text;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'B. L application a le droit de les appeler';
  begin
    resultat := case when
        has_function_privilege('authenticated', 'public.stock_oeufs(uuid,date)', 'execute')
    and has_function_privilege('authenticated', 'public.stock_oeufs_entre(date,date,uuid)', 'execute')
      then 'OK' else 'ECHEC — droit manquant' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'B. Un visiteur sans compte ne calcule rien';
  begin
    resultat := case when not (
        has_function_privilege('anon', 'public.stock_oeufs(uuid,date)', 'execute')
     or has_function_privilege('anon', 'public.stock_oeufs_entre(date,date,uuid)', 'execute'))
      then 'OK' else 'ECHEC — le role anon peut appeler le calcul' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  -- Une vente ne doit JAMAIS etre refusee a cause du stock : le gerant
  -- est devant son client, et un encaissement bloque coute bien plus
  -- cher qu'un stock affiche en negatif.
  verification := 'C. Aucun verrou de stock ne pese sur les ventes';
  begin
    select count(*) into n from pg_trigger g
      join pg_class c on c.oid = g.tgrelid
      join pg_namespace s on s.oid = c.relnamespace
     where s.nspname = 'public' and c.relname = 'ventes'
       and not g.tgisinternal and g.tgname = 'trg_vente_stock';
    resultat := case when n = 0 then 'OK — la vente passe toujours'
                else 'ECHEC — un verrou pourrait bloquer un encaissement' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'C. Le verrou est pose sur les sorties';
  begin
    resultat := case when exists (
        select 1 from pg_trigger g join pg_class c on c.oid = g.tgrelid
          join pg_namespace s on s.oid = c.relnamespace
         where s.nspname = 'public' and c.relname = 'sorties_oeufs'
           and g.tgname = 'trg_sortie_oeufs' and not g.tgisinternal)
      then 'OK' else 'ECHEC' end;
  exception when others then resultat := 'ECHEC' ; end;
  return next;

  verification := 'D. Le stock de depart est declarable';
  begin
    resultat := case when
        to_regprocedure('public.poser_stock_depart(uuid,integer,date)') is not null
    and has_function_privilege('authenticated', 'public.poser_stock_depart(uuid,integer,date)', 'execute')
    and not has_function_privilege('anon', 'public.poser_stock_depart(uuid,integer,date)', 'execute')
      then 'OK' else 'ECHEC' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'D. Le stock de depart entre dans le calcul';
  begin
    resultat := case when exists (
        select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
         where s.nspname = 'public' and p.proname = 'stock_oeufs'
           and pg_get_functiondef(p.oid) like '%stock_oeufs_depart_le%')
      then 'OK' else 'ECHEC — relancez ce fichier' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'INFO. Fermes dont le stock est negatif';
  begin
    select count(*) into n
      from public.fermes f
      join lateral public.stock_oeufs(f.id, current_date) d on true
     where d.reste < 0;
    resultat := case when n = 0 then 'aucune'
                else n::text || ' — il manque des ramassages a saisir, ou des '
                     || 'ventes portent un nombre d alveoles trop grand' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;

  verification := 'INFO. Alveoles en attente de validation';
  begin
    select coalesce(sum(p.nb_alveoles), 0) into n from public.productions p
     where p.statut not in ('valide', 'rejete');
    resultat := case when n = 0 then 'aucune'
                else n::text || ' — elles comptent dans le stock et sont '
                     || 'signalees a part sur l ecran' end;
  exception when others then resultat := 'ECHEC — ' || sqlerrm; end;
  return next;
end $$;

revoke all on function public.idiama_controle_18() from public, anon, authenticated;

notify pgrst, 'reload schema';

select * from public.idiama_controle_18();
