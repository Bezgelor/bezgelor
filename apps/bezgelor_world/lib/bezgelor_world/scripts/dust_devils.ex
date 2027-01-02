defmodule BezgelorWorld.Scripts.DustDevils do
  @moduledoc """
  Dust devils that throw up a player who walks into them (GitHub #1059): the Tanglewind Dust Devils of
  Malgrave (Creature2 36581, this module) and the ones of the Forgotten Arena in the Grimvault
  (58626, `BezgelorWorld.Scripts.ForgottenArenaDustDevils`). They stood and wandered and did nothing.

  The client's tables hold the throw, not which unit casts it when: a poll looks for players round the
  devil (39911 every 1.5 s; the aura 78966 every 5 s, 10 m) and casts the throw at them, Dust Devil Swoop
  (39913, 5 m circle, 40 m arc) or 78965 (30 m arc). Each spell's ForcedMove row is a kind 11 launch, which
  the player's own client flies (`BezgelorWorld.Spell.SupportEffects`), and each spares the player the
  fall: 39913 casts a safe fall after 3 s, 78965 carries one for 6 s.

  A living player who comes within the client's circle is thrown at once, and again on coming back into
  it, but not one who is still loading or rides a taxi or a vehicle: ours (docs/design/designed-values.md, Hazards), as the Whirlwind of a housing plot does
  (`BezgelorWorld.Scripts.Housing.RiderOnTheStorm`).

  Not covered: the Kel Vishal Twister (57217, spell 63807), whose 28 m arc has no safe fall, and the
  Sandstorms (44545) and the other devils (16972, 57182), whose rows are ForcedMove kinds the server does
  not have a world unit do to a player.
  """
  use BezgelorWorld.Script, creature: [36_581], range: 5.0, name: "DustDevils"

  @doc "Spell4 39913, Dust Devil Swoop: a 40 m launch, half gravity and double speed for 7 s, then a safe fall."
  def swoop, do: 39_913

  @doc """
  What a devil does to a player who comes into its circle: cast `spell` at them. Not at one who is dead, is still
  on the loading screen (`BezgelorWorld.Zone.Arrival`) or is carried by a taxi or a vehicle, whose ride moves them.
  """
  def throw(%{alive?: true, arriving?: false, carried?: false} = player, spell),
    do: [{:apply_aura, player.guid, spell, :self}]

  def throw(_player, _spell), do: :ok

  @impl true
  def on_enter_range(player, _ctx), do: throw(player, swoop())
end

defmodule BezgelorWorld.Scripts.ForgottenArenaDustDevils do
  @moduledoc """
  The dust devils of the Forgotten Arena in the Grimvault (Creature2 58626) throw up a player who comes
  within 10 m (`BezgelorWorld.Scripts.DustDevils`).
  """
  use BezgelorWorld.Script, creature: [58_626], range: 10.0, name: "ForgottenArenaDustDevils"

  alias BezgelorWorld.Scripts.DustDevils

  @doc "Spell4 78965: a 30 m launch, no fall damage for 6 s and speed x1.5 for 4.5 s."
  def launch, do: 78_965

  @impl true
  def on_enter_range(player, _ctx), do: DustDevils.throw(player, launch())
end
