defmodule Luxpkgs.Packages.DependencyConstraintTest do
  use ExUnit.Case, async: true

  alias Luxpkgs.Packages.DependencyConstraint

  @cases [
    {"1.0", ">= 1.0", true},
    {"0.9.9", ">= 1.0", false},
    {"1.1.0", "> 1.0", true},
    {"1.0.1", "> 1.0", false},
    {"1.0.1", "> 1.0.0", true},
    {"1.0.0", "> 1.0", false},
    {"1.0.0", "<= 1.0", true},
    {"1.0.1", "<= 1.0", true},
    {"1.1.0", "<= 1.0", false},
    {"1.0.0", "<= 1.0.0", true},
    {"1.0.1", "<= 1.0.0", false},
    {"0.9.9", "< 1.0", true},
    {"1.0", "< 1.0", false},
    {"1.0.0", "< 1.0.1", true},
    {"1.0.1", "< 1.0.1", false},
    {"3.1.3", "== 3.1.3", true},
    {"3.1.4", "== 3.1.3", false},
    {"3.1.4", "~= 3.1.3", true},
    {"3.1.3", "~= 3.1.3", false},
    {"1.4.0", "~= 1.5", true},
    {"1.6.0", "~= 1.5", true},
    {"1.5.0", "~= 1.5", false},
    {"1.5.0-1", "~= 1.5", false},
    {"1.4.0", ">= 1.0, ~= 1.5", true},
    {"1.5.0", ">= 1.0, ~= 1.5", false},
    {"0.9.0", ">= 1.0, ~= 1.5", false},
    {"1.5.0", "~= 1.5, ~= 2.0", false},
    {"2.0.0", "~= 1.5, ~= 2.0", false},
    {"1.6.0", "~= 1.5, ~= 2.0", true},
    {"1.5.0", "!= 1.5", false},
    {"1.6.0", "!= 1.5", true},
    {"1.0-2", "~= 1.0-1", false},
    {"1.2", "~> 1.2", true},
    {"1.2.3", "  ~> 1.2  ", true},
    {"1.2.9", "~> 1.2", true},
    {"1.4", "~> 1.2", false},
    {"1.1.9", "~> 1.2", false},
    {"1.2.3", "~> 1.2.3", true},
    {"1.2.3.4", "~> 1.2.3", true},
    {"1.2.4", "~> 1.2.3", false},
    {"1.9.0-2", "~> 1", true},
    {"2.0.0-1", "~> 1", false},
    {"0.5.9-1", "~> 0.5", true},
    {"0.6.0-1", "~> 0.5", false},
    {"0.0.6", "~> 0.0.6", true},
    {"0.0.7", "~> 0.0.6", false},
    {"1.2.3", "1.2.3", true},
    {"1.2.4", "1.2.3", false},
    {"1.0-1", "== 1.0-1", true},
    {"1.0-2", "== 1.0-1", true},
    {"1.0-2", ">= 1.0-1", true},
    {"1.0-1", ">= 1.0-2", true},
    {"0.9-1", ">= 1.0-2", false},
    {"1.0-1", "~> 1.0-1", true},
    {"1.0-2", "~> 1.0-1", true},
    {"1.1-1", "~> 1.0-1", false},
    {"3.0-rc1", "== 3.0-rc1", true},
    {"3.0-rc1", "< 3.0", false},
    {"3.0.0-rc1", "< 3.0.0", false},
    {"3.0.0-rc1", ">= 3.0.0", true},
    {"2.1.0.10-1", ">= 2.1.0", true},
    {"2.1.0-1", ">= 2.1.0", true},
    {"2.0.9-1", ">= 2.1.0", false},
    {"2.1.0.10-1", "< 2.1.0", false},
    {"2.1.0.10-1", "> 2.1.0", true},
    {"1.5", ">= 1.0, < 2.0", true},
    {"2.0", ">= 1.0, < 2.0", false},
    {"0.9", ">= 1.0, < 2.0", false},
    {"1.5", ">=1.0,<2.0", true},
    {"1.2", "  >= 1.0 ,   < 2.0  ", true},
    {"0.10.0", ">= 0.4", true},
    {"1.16.0.1", "~> 1.16", true},
    {"1.16.0.1", ">= 1.16.0", true},
    {"1.2.3", "@1.2.3", true},
    {"3.0-rc1", "@3.0-rc1", true},
    {"1.2.3", "*", true},
    {"3.0-rc1", "*", true},
    {"dev-1", "dev", true},
    {"dev", "dev", true},
    {"scm-1", "dev", false},
    {"scm-2", "==scm", true},
    {"git-1", "git", true},
    {"1.2.3", "not-version", false},
    {"1.2.4", "^1.2.3", true},
    {"1.3.0", "^1.2.3", true},
    {"2.0.0", "^1.2.3", false},
    {"1.2.2", "^1.2.3", false},
    {"0.2.9", "^0.2.3", true},
    {"0.3.0", "^0.2.3", false},
    {"0.0.3", "^0.0.3", true},
    {"0.0.4", "^0.0.3", false},
    {"1.2.4", "~1.2.3", true},
    {"1.3.0", "~1.2.3", false},
    {"1.9.0", "~1", true},
    {"2.0.0", "~1", false},
    {"1.2.5", "=1.2", true},
    {"1.3.0", "=1.2", false},
    {"1.0.0", ">= 2.0", false},
    {"1.0.0", "== 2.0", false},
    {"1.0.0", "", false},
    {"1.0.0", ">= 1.0, ", false},
    {"1.0.0", "=> 1.0", false},
    {"1.0.0", ">= nope!", false},
    {"1.0.0", "~= nope!", false},
    {"not a version", ">= 1.0", false},
    {"", ">= 1.0", false},
    {"1.0-", "*", false},
    {"1.0.0", "&gt;= 1.0", true}
  ]

  test "matches Lux version constraints" do
    for {version, constraint, expected} <- @cases do
      assert DependencyConstraint.satisfies?(version, constraint) == expected,
             "expected #{inspect(version)} to #{if expected, do: "satisfy", else: "not satisfy"} #{inspect(constraint)}"
    end
  end

  test "accepts parsed Version structs" do
    assert DependencyConstraint.satisfies?(Version.parse!("1.2.3"), ">= 1.2")
    refute DependencyConstraint.satisfies?(Version.parse!("1.2.3"), ">= 2.0")
  end

  test "returns false for non-string inputs" do
    refute DependencyConstraint.satisfies?(nil, ">= 1.0")
    refute DependencyConstraint.satisfies?("1.0.0", nil)
  end

  test "orders versions with Lux tiebreakers" do
    assert DependencyConstraint.compare_versions("2.1.0.10-1", "2.1.0-1") == :gt
    assert DependencyConstraint.compare_versions("1.0-2", "1.0-1") == :gt
    assert DependencyConstraint.compare_versions("1.0.0-2", "1.0.0-10") == :lt
    assert DependencyConstraint.compare_versions("1.0.0", "1.0.0-1") == :eq
    assert DependencyConstraint.compare_versions("dev-1", "1.0.0") == :gt
    assert DependencyConstraint.compare_versions("1.0.0", "scm-1") == :lt
    assert DependencyConstraint.compare_versions("scm-1", "git-1") == :gt
    assert DependencyConstraint.compare_versions("git-2", "git-1") == :gt
    assert DependencyConstraint.compare_versions("bad", 1) == :error
  end
end
