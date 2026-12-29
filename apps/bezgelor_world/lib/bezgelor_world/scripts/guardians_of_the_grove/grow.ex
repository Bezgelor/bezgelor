defmodule BezgelorWorld.Scripts.GuardiansOfTheGrove.Grow do
  @moduledoc """
  The three buttons of a Seed of Hope (Creature2 54790) in Guardians of the Grove: using the seed shows them for 30 s (Spell4 61239, bar 502 in
  the first build phase, bar 503 in the rests), and each is a spell that only signals the client's server script (RavelSignal): "PE523 - Grow
  Offensive / Defensive / Special Sproutling". The battle hears which form the player chose and for which seed.

  The rests' bar has a dummy (61504) in the Special Sproutling's place: it grows nothing.
  """
  use BezgelorWorld.Script, spell: [61_250, 61_252, 61_253], name: "GuardiansOfTheGrove.Grow"

  @forms %{61_250 => :offensive, 61_252 => :defensive, 61_253 => :special}

  @impl true
  def on_cast(caster, spell4_id, targets, _ctx),
    do: [
      {:signal, {:public_event, 523}, :grow,
       %{player: caster, form: @forms[spell4_id], targets: targets}}
    ]
end
