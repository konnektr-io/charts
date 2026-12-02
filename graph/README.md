# graph Helm Chart

Deploys the Konnektr Graph API, the events workers and a CloudNativePG
PostgreSQL cluster with **Apache AGE** + **pgvector** — plus PostGIS and/or
TimescaleDB, depending on the image variant you pick.

## Database images

The database images are published by
[`konnektr-io/cnpg-age-containers`](https://github.com/konnektr-io/cnpg-age-containers)
and all bundle AGE on top of a CloudNativePG PostgreSQL image:

| Image variant                     | Extensions                         | Published for (PostgreSQL major) |
| --------------------------------- | ---------------------------------- | -------------------------------- |
| `age-pgvector`                    | AGE, pgvector                      | 16, 17, 18                       |
| `age-pgvector-postgis`            | AGE, pgvector, PostGIS             | 16, 17, 18                       |
| `age-pgvector-timescale`          | AGE, pgvector, TimescaleDB         | 17, 18                           |
| `age-pgvector-postgis-timescale`  | AGE, pgvector, PostGIS, TimescaleDB| 17, 18                           |
| `age`                             | AGE + pgvector, i.e. same content as `age-pgvector` — **not offered** | —                        |

The chart defaults to `age-pgvector` (AGE + pgvector, no PostGIS) on PostgreSQL 18
with **AGE 1.8.0**. The PostgreSQL 16/17 images stay on AGE 1.6.0, the newest AGE
published for those majors. An **existing** cluster can be moved to 1.8.0 in place, but
only through a prepare → `pg_upgrade` → `ALTER EXTENSION` → finish sequence, not a
rolling image change — see
[Moving an existing cluster to AGE 1.8.0](#moving-an-existing-cluster-to-age-180).

The bare `age` image is not offered on purpose: it and `age-pgvector` have the
same extension content (pgvector is provided by the CloudNativePG `standard` base
image, which is why no variant installs it per image — see
[cnpg-age-containers#3](https://github.com/konnektr-io/cnpg-age-containers/issues/3)),
and `age` is kept published there only so existing pins keep resolving. Offering
both here would be two names for one image; `age-pgvector*` states the
requirement the Graph has. Verify what an image actually ships with:

```bash
psql -c "SELECT name, default_version FROM pg_available_extensions
          WHERE name IN ('age','vector','postgis','timescaledb') ORDER BY 1;"
```

## Choosing an image variant

The image is chosen once, in `cluster.imageCatalog.images`, and the CNPG `cluster`
subchart turns that list into an `ImageCatalog` and an `imageCatalogRef` with the
major from `cluster.version.postgresql` — the image follows the major instead of a
pinned tag, and `cluster.cluster.imageName` is empty on purpose:

```yaml
cluster:
  enabled: true
  version:
    major: 18
    postgresql: "18"          # the major CloudNativePG resolves from the catalog
  imageCatalog:
    create: true
    images:
      - {major: 16, image: ghcr.io/konnektr-io/age-pgvector:16-1.6.0-standard-trixie}
      - {major: 17, image: ghcr.io/konnektr-io/age-pgvector:17-1.6.0-standard-trixie}
      - {major: 18, image: ghcr.io/konnektr-io/age-pgvector:18-1.8.0-standard-trixie}
```

To run PostGIS, replace that list (the exact block for every variant is in
`values.yaml` next to the setting):

```yaml
cluster:
  imageCatalog:
    images:
      - {major: 18, image: ghcr.io/konnektr-io/age-pgvector-postgis:18-1.8.0}
```

That is the whole change: the bootstrap SQL already creates whatever extensions the
image carries (see below), so nothing else needs overriding. The same applies to
`age-pgvector-timescale` / `age-pgvector-postgis-timescale` (add `timescaledb` to
`shared_preload_libraries` there).

To pin a specific image instead — a digest, or something not in the catalog — empty
the list and use `imageName`:

```yaml
cluster:
  imageCatalog:
    images: []
  cluster:
    imageName: ghcr.io/konnektr-io/age-pgvector@sha256:…
```

The chart fails the render rather than silently picking one when the two are
combined (`imageCatalog.images` wins in the subchart, so a `imageName` next to it
would be ignored), when `version.major` or `version.age` are set (nothing reads
them), when the selected major has no catalog entry, or when the configuration
would fall back to the upstream `<type>` image, which has no AGE at all.

### Moving an existing cluster to AGE 1.8.0

`version.postgresql: "18"` boots a **new** cluster on AGE 1.8.0. An existing database
created by an older AGE needs more than an image swap: the extension version is
recorded in the database, and the pods moving onto a 1.8.0 image leave `age` where it
was. Measured on the published images:

| | Result |
|---|---|
| database created by `age-pgvector:18-1.7.0-*`, served by `…:18-1.8.0-*` | `age` stays `1.7.0`; `ALTER EXTENSION age UPDATE` → `ERROR: extension "age" has no update path from version "1.7.0" to "1.8.0"` |
| reads on that database (`cypher … MATCH … RETURN`) | `ERROR: type with OID 0 does not exist` — every read fails while `CREATE` still writes, so it breaks quietly |
| a **fresh** database on the same 1.8.0 image | works: `age` 1.8.0, `MATCH` returns rows |

Both failures have the same cause: the images used to ship only AGE's *install* script,
so there was no update path and no `age_finish_pg_upgrade()` at all. Since
[cnpg-age-containers#6](https://github.com/konnektr-io/cnpg-age-containers/issues/6)
the images also carry AGE's update-path scripts (`age--1.6.0--1.7.0.sql`,
`age--1.7.0--1.8.0.sql`), which makes the extension upgradeable **in place**. Per
database that has AGE, in this order:

```sql
-- 1. on the PG16 cluster, BEFORE changing version.postgresql
\i age_pg_upgrade_functions.sql        -- helper extracted from the 18 image, below
SELECT ag_catalog.age_prepare_pg_upgrade();
DROP FUNCTION ag_catalog.age_prepare_pg_upgrade(),
              ag_catalog.age_finish_pg_upgrade(),
              ag_catalog.age_revert_pg_upgrade_changes();

-- 2. set cluster.version.postgresql: "18"; CloudNativePG runs pg_upgrade

-- 3. on the new cluster
ALTER EXTENSION age UPDATE TO '1.8.0';        -- walks 1.6.0 → 1.7.0 → 1.8.0
SELECT ag_catalog.age_finish_pg_upgrade();    -- remaps ag_graph/ag_label OIDs
```

Step 1 is not optional. `pg_upgrade` rejects the cluster while `ag_graph.namespace` is
`regnamespace` (`Your installation contains one of the reg* data types in user
tables`), and the prepare helper does not exist on an older AGE — it is created by
`age--1.7.0--1.8.0.sql`, i.e. on the *target* image only. It is plain `plpgsql` and
touches only `ag_graph`, `ag_label` and `ag_graph_namespace_index`, which have the same
shape at 1.6.0, so extract it once and load it:

```bash
docker run --rm --entrypoint sh ghcr.io/konnektr-io/age-pgvector:18-1.8.0-standard-trixie -c \
  "awk '/^CREATE FUNCTION ag_catalog[.]age_(prepare|finish|revert)_pg_upgrade/{p=1} p{print} p&&/^[\$]function[\$];/{p=0}' \
   /usr/share/postgresql/18/extension/age--1.7.0--1.8.0.sql" > age_pg_upgrade_functions.sql
```

Without a Docker daemon, `crane export <image> - | tar -xO
usr/share/postgresql/18/extension/age--1.7.0--1.8.0.sql` produces the same SQL to pipe
through the same `awk`.

**Dropping the helpers again is mandatory.** The delta recreates them with plain
`CREATE FUNCTION`, so a leftover definition aborts the whole update:

```
ERROR:  function "age_prepare_pg_upgrade" already exists with same argument types
CONTEXT:  ... extension script file "age--1.7.0--1.8.0.sql", near line 33
```

The update is one transaction, so nothing is half-applied and `extversion` simply stays
put — recoverable, but it costs a cycle. What has to survive is the *state* prepare
leaves behind (`ag_graph.namespace` as `oid` plus `public._age_pg_upgrade_backup`), not
the function.

`age_finish_pg_upgrade()` stays manual even though CloudNativePG's post-upgrade hook
runs `$PGDATA/update_extensions.sql` (`ALTER EXTENSION "age" UPDATE;`): the hook moves
the version, while the namespace OIDs are remapped by name through the backup table,
which `pg_upgrade` cannot rebuild. Check `extversion` after the pods come up — if the
hook already did it (`1.8.0`), only the `finish` call is left.

Caveats worth reading before a batch:

- the database must be at **AGE 1.6.0** to cross to 1.8.0 in one hop; a 1.5.0 database
  has to step through a PG16/1.6.0 image that actually ships `age--1.5.0--1.6.0.sql` (the
  rebuilt `16-1.6.0-standard-trixie`, e.g. `…-6a4f645`) and run
  `ALTER EXTENSION age UPDATE TO '1.6.0'` there. A cluster still running a pre-fix
  `16-1.6.0-standard-trixie` digest carries no such delta, so move it onto the rebuilt image
  first — otherwise that step has no path either;
- prepare **before** the major upgrade. `ALTER EXTENSION age UPDATE` on an unprepared
  cluster now succeeds where it used to error, leaving a 1.8.0 catalog with stale
  namespace OIDs — the failure only appears on the next cypher read;
- verify with reads, not writes: per-graph vertex/edge counts against a pre-upgrade
  baseline, and
  `SELECT count(*) FROM ag_catalog.ag_label l LEFT JOIN ag_catalog.ag_graph g ON g.graphid = l.graph WHERE g.graphid IS NULL` → `0`.
  `ag_graph.graphid` itself changes during the remap (16984 → 16403 in our run); only the
  links have to stay consistent;
- to abort after preparing but before the major upgrade, recreate the helpers from the
  snippet above and call `SELECT ag_catalog.age_revert_pg_upgrade_changes();`;
- this prevents the breakage, it does not repair it. A cluster that already lost its
  reads by moving onto a newer image **without** preparing is a restore, not a
  late `prepare` + `finish`;
- keep **both** majors in `imageCatalog.images` while a migration is in flight, and change
  only `version.postgresql`. Reverting that one value is the rollback: CloudNativePG deletes
  the upgrade job and restarts the cluster on the image recorded in its status
  (`status.pgDataImageInfo.image`), so the revert itself does not need the catalog — but after
  it the cluster asks for the source major again, and the chart fails the render when the
  selected major has no catalog entry;
- pin the target image for a rollout that has to be reviewable: use the row's immutable
  `<tag>-<short-sha>` form, or a digest through `imageName`. The canonical tags are re-pushed
  by every build, so two clusters can otherwise claim the same tag and run different images.

A new cluster still needs none of this: `version.postgresql: "18"` creates AGE 1.8.0
directly, and `CREATE EXTENSION age` is always the version the image ships.


## Bootstrap SQL

`cluster.cluster.initdb.postInitApplicationSQL` carries the AGE recipe
(pgvector, AGE, the `ag_catalog` grants, the logical-replication user,
publication and slot). The extensions that only *some* image variants ship
(`postgis`, `postgis_topology`, `fuzzystrmatch`, `postgis_tiger_geocoder`,
`timescaledb`) are created by a single guarded statement: each one is attempted
inside its own exception block, so an extension the image does not provide is
logged and skipped instead of failing the bootstrap. That is why switching
between image variants never requires replacing this list — values lists
replace, they do not merge, so an overridden copy would silently stop receiving
chart fixes.

The guarded statement is dollar-quoted with a **named tag** (`DO $body$ … END
$body$;`), never `$$`. CloudNativePG passes `postInitApplicationSQL` to the
`initdb` Job as a CLI flag and re-parses it inside the instance manager, and that
`shellquote` round trip collapses a `$$` pair into a single `$` — the server then
receives `DO $ DECLARE … END $;` and `initdb` aborts with `42601 syntax error at
or near "$"`, leaving the cluster in `Setting up primary` forever (charts 0.16.0
through 0.16.2 shipped it that way; a named tag survives verbatim, and is the
workaround upstream recommends in
[cloudnative-pg#4042](https://github.com/cloudnative-pg/cloudnative-pg/issues/4042)).
Keep the tag when overriding this list: `$$` works in `psql`, but not through
this flag. If you need `postInitApplicationSQLRefs` instead, the same statement is
fine there — a Secret/ConfigMap reference bypasses the quoting path entirely.

Notable consequences:

- `vector` and `age` stay unguarded: every supported image ships them, and a
  wrong image should fail loudly.
- The list runs **once**, at `initdb`. Existing clusters keep whatever their
  bootstrap created; changing the list does not touch a running database.
- TimescaleDB needs to be preloaded, so for a `*-timescale*` image also set:

  ```yaml
  cluster:
    cluster:
      postgresql:
        shared_preload_libraries:
          - age
          - timescaledb
  ```

  The extension itself is created by the guarded statement — no SQL override.

### After the image's extensions change

`postInitApplicationSQL` runs **once, at `initdb`**, so it never modifies an
existing database. The library that backs an extension travels with the image, but
the extension's version is fixed when it is created — so when you roll an existing
cluster onto an image that ships a different version, the database keeps the old
one until you reconcile it.

The `age-pgvector*` images shipped pgvector **0.8.6** from an apt package and now
inherit **0.8.7** from the CloudNativePG base image (see
[cnpg-age-containers#3](https://github.com/konnektr-io/cnpg-age-containers/issues/3)),
so after such a roll, run this once against the application database:

```sql
SELECT extversion FROM pg_extension WHERE extname = 'vector';               -- installed
SELECT default_version FROM pg_available_extensions WHERE name = 'vector';  -- shipped by the image
ALTER EXTENSION vector UPDATE;                                              -- no-op when they match
```

```bash
kubectl exec -n <namespace> <cluster>-1 -- \
  psql -U postgres -d app -c 'ALTER EXTENSION vector UPDATE;'
```

Run it as the owner of the extension — the bootstrap superuser (`postgres`, needs
`enableSuperuserAccess: true`, the chart/subchart default), not `app`. It is a
catalog change only: existing ivfflat/HNSW indexes stay valid and there is nothing
to rebuild (verified on a 0.8.6 database served by a 0.8.7 image, index
`indisvalid = 1` before and after), and repeating it is a harmless no-op. New
clusters need nothing. Same procedure for other image changes that bump an
extension the bootstrap SQL created (e.g. a PostGIS rebuild).

## Verifying a change

```bash
helm dependency update graph
helm lint graph --set cluster.enabled=true
./scripts/verify-graph-connection-string.sh
./scripts/verify-graph-image-catalog.sh
```

`scripts/verify-graph-image-catalog.sh` asserts on what the cluster will actually
run: the rendered catalog entries (every entry an `age-pgvector*` image tagged with
its own major, no bare `age`), that the Cluster carries an `imageCatalogRef` and no
`imageName` (so the catalog is the image path, not dead weight), that the documented
variant switch and `images: []` escape hatch render, that the rendered bootstrap SQL
keeps the AGE recipe with PostGIS guarded, and that the contradictory-value cases
above are rejected. Both scripts run in the `test-charts` job of
`Publish Helm Charts`.
