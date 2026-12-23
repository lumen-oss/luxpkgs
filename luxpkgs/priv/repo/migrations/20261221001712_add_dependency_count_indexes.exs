defmodule Luxpkgs.Repo.Migrations.AddDependencyCountIndexes do
  use Ecto.Migration

  def up do
    execute("""
    create function luxpkgs_dependency_names(metadata jsonb)
    returns text[]
    language sql
    immutable
    parallel safe
    as $$
      with declarations as (
        select entry #>> '{}' as declaration
        from jsonb_array_elements(
          case
            when jsonb_typeof(metadata -> 'dependencies') = 'array' then metadata -> 'dependencies'
            else '[]'::jsonb
          end
        ) as entry
        where jsonb_typeof(entry) = 'string'

        union all

        select entry #>> '{}' as declaration
        from jsonb_array_elements(
          case
            when jsonb_typeof(metadata -> 'build_dependencies') = 'array' then metadata -> 'build_dependencies'
            else '[]'::jsonb
          end
        ) as entry
        where jsonb_typeof(entry) = 'string'
      ),
      names as (
        select lower(substring(btrim(declaration) from '^[A-Za-z0-9._-]+')) as name
        from declarations
      )
      select coalesce(array_agg(distinct name), array[]::text[])
      from names
      where name is not null and name not in ('lua', 'luajit')
    $$;
    """)

    execute("""
    create index releases_dependency_names_gin_index
    on releases using gin (luxpkgs_dependency_names(metadata))
    """)

    execute("""
    create index packages_active_lower_name_index
    on packages (lower(name))
    where status = 'active'
    """)
  end

  def down do
    execute("drop index if exists packages_active_lower_name_index")
    execute("drop index if exists releases_dependency_names_gin_index")
    execute("drop function if exists luxpkgs_dependency_names(jsonb)")
  end
end
