defmodule BezgelorWorld.Ability.ClassKitCoverageTest do
  @moduledoc """
  How much of a level 50 character's kit the spell system runs, per class: every ability at tier index 1 and at the
  highest, and every AMP of the class (`BezgelorWorld.ClassKit`).

  The figure is published as `docs/community/test-reports/class-kits.json`. This test works it out again and fails when
  the file says something else. After a change that is meant to move it, write the file anew:

      cd apps/bezgelor_world
      KIT_COVERAGE=write mix test test/ability/class_kit_coverage_test.exs
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Abilities
  alias BezgelorWorld.ClassKit

  @report Path.expand("../../../../docs/community/test-reports/class-kits.json", __DIR__)

  test "a class has 32 abilities by level 50: 27 by level alone, three by an AMP, two by the Primal Matrix" do
    for {class, name} <- ClassKit.classes() do
      abilities = ClassKit.abilities(class)

      gates =
        Enum.frequencies_by(abilities, fn
          %{gate: {:amp, _}} -> :amp
          %{gate: gate} -> gate
        end)

      assert gates == %{none: 27, amp: 3, matrix: 2}, name
      assert Enum.all?(abilities, &(&1.tiers == [1, 9])), name
      assert length(ClassKit.amps(class)) == 87, name
    end
  end

  test "every ability does something, at tier index 1 and at the highest" do
    idle =
      for {class, name} <- ClassKit.classes(),
          ability <- ClassKit.abilities(class),
          tier <- ability.tiers,
          id = Abilities.tier_spell4(ability.base, tier),
          not ClassKit.acts?(id),
          do: {name, id, ClassKit.name(id)}

    assert idle == [], "abilities that do nothing: #{inspect(idle, pretty: true)}"
  end

  test "every AMP of a class has a spell, and it does something" do
    idle =
      for {class, name} <- ClassKit.classes(),
          amp <- ClassKit.amps(class),
          amp.spell4IdAugment == 0 or not ClassKit.acts?(amp.spell4IdAugment),
          do: {name, amp.id, ClassKit.name(amp.spell4IdAugment)}

    assert idle == [], "AMPs that do nothing: #{inspect(idle, pretty: true)}"
  end

  test "the published figure is what the server does today" do
    report = ClassKit.report()

    if System.get_env("KIT_COVERAGE") == "write",
      do: File.write!(@report, Jason.encode!(report, pretty: true) <> "\n")

    published = @report |> File.read!() |> Jason.decode!()
    now = report |> Jason.encode!() |> Jason.decode!()

    for {class, was} <- Enum.zip(now["classes"], published["classes"]) do
      assert class == was,
             "#{class["name"]}: the published figure is out of date (see the moduledoc)"
    end

    assert now == published
  end
end
