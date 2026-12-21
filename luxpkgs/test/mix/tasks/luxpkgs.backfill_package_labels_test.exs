defmodule Mix.Tasks.Luxpkgs.BackfillPackageLabelsTest do
  use Luxpkgs.DataCase, async: false

  import Ecto.Query
  import ExUnit.CaptureIO
  import Luxpkgs.AccountsFixtures, only: [user_scope_fixture: 0]
  import Luxpkgs.PackagesFixtures

  alias Luxpkgs.Packages.Package
  alias Luxpkgs.Repo

  test "creates labels for packages that only have labels in release metadata" do
    scope = user_scope_fixture()
    package = package_fixture(scope)

    release_fixture(scope, package,
      version: "1.0.0-1",
      metadata: %{"labels" => ["Web Framework"]}
    )

    clear_package_labels(package)

    output = run_task()

    assert output =~ "Processed: 1"
    assert output =~ "Updated: 1"
    assert label_names(package) == ["Web Framework"]
  end

  test "is idempotent across repeated runs" do
    scope = user_scope_fixture()
    package = package_fixture(scope)

    release_fixture(scope, package,
      version: "1.0.0-1",
      metadata: %{"labels" => ["Web Framework"]}
    )

    clear_package_labels(package)

    assert run_task() =~ "Updated: 1"
    first_names = label_names(package)
    first_count = package_label_count(package)

    output = run_task()
    assert output =~ "Processed: 1"
    assert output =~ "Updated: 0"
    assert label_names(package) == first_names
    assert package_label_count(package) == first_count
  end

  test "uses the latest non-yanked release" do
    scope = user_scope_fixture()
    package = package_fixture(scope)

    release_fixture(scope, package, version: "1.0.0-1", metadata: %{"labels" => ["Stable"]})

    release_fixture(scope, package,
      version: "2.0.0-1",
      yanked_at: DateTime.utc_now() |> DateTime.truncate(:second),
      metadata: %{"labels" => ["Yanked"]}
    )

    clear_package_labels(package)

    run_task()

    assert label_names(package) == ["Stable"]
  end

  defp clear_package_labels(package) do
    Repo.delete_all(from pl in "package_labels", where: pl.package_id == ^package.id)
  end

  defp label_names(package) do
    Package
    |> Repo.get!(package.id)
    |> Repo.preload(:labels)
    |> Map.fetch!(:labels)
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  defp package_label_count(package) do
    Repo.aggregate(
      from(pl in "package_labels", where: pl.package_id == ^package.id),
      :count
    )
  end

  defp run_task do
    capture_io(fn ->
      Mix.Tasks.Luxpkgs.BackfillPackageLabels.run([])
    end)
  end
end
