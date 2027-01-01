defmodule BezgelorWorld.Scripts.Housing.Blessings do
  @moduledoc """
  The Eldan Statue (HousingPlugItem 90) and the Warhorn (210), 1x1 plot plugs (GitHub #1020). A finished plug stands its
  unit (Creature2 25233, 56144) at its statue or its horn (`BezgelorWorld.Housing.Plugs.prop_units/2`).
  Research: `docs/research/2026-12-24-housing-scenery-plugs.md`.

  **From the client tables** (reference): the statue is used with Spell4 47380 (5 m) and the horn with 62581 (12 m, the
  sound of a horn). The "Housing Statue Buff" and "Housing Warhorn Buff" spells last an hour each and share one spell
  group, and the client offers neither the statue nor the horn to a player who has a spell of that group on them, nor to
  anyone but the residence's owner and those with a neighbour entry there, as a roommate has (Prerequisite 17536). The
  script asks the same.

  **From a player's comment on the statue's archived page** (reference): it "provides one of 4 buffs" of 60 minutes (health
  regeneration, damage, resistance, movement speed), which "doesn't stack with the Warhorn, and can be used by everyone
  with no cooldown"; a buff can be cancelled to get another.

  **Designed** (docs/design/designed-values.md, "Eldan Statue and Warhorn"): which one comes is drawn at random. Logs
  `[Script] Blessings`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context

  @statue 25_233
  @warhorn 56_144

  # Regeneration, Resist the Elements, Rage of the Eldan, Eldan Quickness; Alacrity, Focus, Health, Precision,
  # Protection, Enmity.
  @blessings %{
    @statue => [31_164, 31_239, 31_242, 31_249],
    @warhorn => [63_540, 63_541, 63_543, 63_544, 63_545, 63_546]
  }

  # Every spell of their group: these and the statue's Light Feet, which no player saw it give.
  @group [31_250 | Enum.flat_map(@blessings, &elem(&1, 1))]

  @doc "The statue's and the horn's Creature2 ids => the Spell4 ids each gives one of."
  def blessings, do: @blessings

  @doc "The Spell4 ids of which a player has one at a time."
  def group, do: @group

  @impl true
  def on_activate(%{guid: player}, %{creature_id: id}, kind, ctx)
      when is_map_key(@blessings, id) and kind in [:activate, :plain] do
    if Context.residence_relation(ctx, player) in [nil, :visitor] or
         Enum.any?(@group, &Context.has_aura?(ctx, player, &1)) do
      :ok
    else
      spell = Enum.random(Map.fetch!(@blessings, id))
      [{:log, :info, "#{player} was given #{spell} by #{id}"}, {:apply_aura, player, spell}]
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
