defmodule BezgelorWorld.Zone.VanityPetsTest do
  @moduledoc "How a vanity pet walks after its owner (`BezgelorWorld.Zone.VanityPets.follow/3`)."
  use ExUnit.Case, async: true

  alias BezgelorProtocol.CreatureMovement
  alias BezgelorWorld.Zone.VanityPets

  @start {1000.0, 10.0, 1000.0}

  defp pet(rotation \\ {0.0, 0.0, 0.0}) do
    owner = %{guid: 1, position: @start, rotation: rotation, faction: 166}
    VanityPets.new(owner, 69_027, nil, 2, 0)
  end

  defp commands([{:all, packet}]), do: packet.commands

  test "a pet walks as other creatures do: moving, on the ground, faced along its path" do
    {pet, sent} = VanityPets.follow(pet(), {1012.0, 10.0, 1000.0}, 1_000)

    [%{type: :set_position_path, positions: [@start, {1009.0, 10.0, 1000.0}] = path, speed: speed}] =
      Enum.filter(commands(sent), &(&1.type == :set_position_path))

    assert commands(sent) == CreatureMovement.path_commands(path, speed)

    # Who comes into view later sees it face where its walk ended.
    assert pet.rotation == CreatureMovement.path_end_rotation(path, @start, {0.0, 0.0, 0.0})
  end

  # The owner moves at `speed` for a minute; the zone looks four times a second.
  defp run(speed) do
    Enum.reduce(1..240, {pet(), []}, fn tick, {pet, seen} ->
      now = tick * 250
      owner = {1000.0 + speed * now / 1000, 10.0, 1000.0}
      standing? = pet.arrives_at < now
      {pet, sent} = VanityPets.follow(pet, owner, now)
      placed? = sent != [] and not Enum.any?(commands(sent), &(&1.type == :set_position_path))
      gap = VanityPets.distance(VanityPets.position(pet, now), owner)
      {pet, [%{now: now, gap: gap, placed?: placed?, standing?: standing?} | seen]}
    end)
    |> elem(1)
  end

  for {how, speed} <- [{"runs", 10.0}, {"sprints", 15.0}, {"rides", 22.0}] do
    test "a pet keeps up with an owner who #{how}, without a jump or a stop" do
      seen = run(unquote(speed))
      refute Enum.any?(seen, & &1.placed?), "the pet was put beside its owner instead of walking"

      # Under way: after its first two legs.
      steady = Enum.filter(seen, &(&1.now > 3_000))
      refute Enum.any?(steady, & &1.standing?), "the pet stood still between two legs"
      assert Enum.max(Enum.map(steady, & &1.gap)) < 3.0 + 2.5 * unquote(speed)
    end
  end

  test "a pet out of reach is put beside its owner, standing on the ground" do
    {pet, sent} = VanityPets.follow(pet(), {1100.0, 10.0, 1000.0}, 1_000)
    assert %{position: {1097.0, 10.0, 1000.0}, blend: false} = List.last(commands(sent))
    assert %{type: :set_state_default} = hd(commands(sent))
    assert VanityPets.position(pet, 1_000) == {1097.0, 10.0, 1000.0}
  end

  test "a leg of another length has its own speed" do
    # (9 m to the point 3 m beside the owner)
    owner = {1012.0, 10.0, 1000.0}
    assert {:walk, {1009.0, 10.0, 1000.0}, speed} = VanityPets.leg(@start, owner, 600)
    assert_in_delta speed, 15.0, 0.01
  end

  test "a pet near its owner stays where it is" do
    assert {%{to: @start}, []} = VanityPets.follow(pet(), {1004.9, 10.0, 1000.0}, 1_000)
  end
end
