defmodule BezgelorWorld.Zone.BindPromptTest do
  @moduledoc """
  A Transmat Terminal's question (`BezgelorWorld.Zone.BindPrompt`, Spell4 8566): one window at a
  time, about the terminal pressed last, and a cast that shows the spell without its effects.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.BindPrompt

  @player %{
    guid: 0x2000_0001,
    type: :player,
    position: {1.0, 2.0, 3.0},
    rotation: {1.5, 0.0, 0.0}
  }
  @terminal 77
  @other_terminal 78
  @units %{
    @terminal => %{guid: @terminal, type: :creature, position: {2.0, 2.0, 3.0}},
    @other_terminal => %{guid: @other_terminal, type: :creature, position: {3.0, 2.0, 3.0}}
  }

  defp world, do: %{unit: &Map.get(@units, &1)}

  defp opcodes(actions), do: for({_to, opcode, data} <- actions, is_binary(data), do: opcode)

  # The only open question's cast id.
  defp open(caster) do
    assert [cast_id] = Map.keys(caster.pending)
    cast_id
  end

  test "the client's spell for a terminal is GameFormula 472's" do
    assert BindPrompt.spell4_id() == 8_566
  end

  test "a press opens the window and waits for the answer" do
    {caster, actions} = BindPrompt.ask(Caster.new(), @player, @terminal, 9, 0)

    assert opcodes(actions) == [:server_spell_start]
    assert BindPrompt.terminal(caster, open(caster)) == @terminal
    assert BindPrompt.terminal(caster, open(caster) + 1) == nil
  end

  test "another press closes the open window and asks about the terminal pressed last" do
    {caster, _} = BindPrompt.ask(Caster.new(), @player, @terminal, 9, 0)
    first = open(caster)
    {caster, actions} = BindPrompt.ask(caster, @player, @other_terminal, 10, 500)

    assert List.first(opcodes(actions)) == :server_spell_interrupted1
    assert List.last(opcodes(actions)) == :server_spell_start
    assert open(caster) != first
    assert BindPrompt.terminal(caster, first) == nil
    assert BindPrompt.terminal(caster, open(caster)) == @other_terminal
  end

  test "No ends the question, and the terminal can be pressed again" do
    {caster, _} = BindPrompt.ask(Caster.new(), @player, @terminal, 9, 0)
    id = open(caster)
    {caster, _} = Caster.client_side_interaction(caster, id, :started, @player, 10, world())
    assert BindPrompt.terminal(caster, id) == @terminal
    {caster, actions} = Caster.client_side_interaction(caster, id, :failed, @player, 20, world())

    assert :server_spell_interrupted1 in opcodes(actions)
    assert caster.pending == %{}
    {caster, actions} = BindPrompt.ask(caster, @player, @terminal, 11, 30)
    assert opcodes(actions) == [:server_spell_start]
    assert BindPrompt.terminal(caster, open(caster)) == @terminal
  end

  # Spell4 8566's rows: a change of the player's move speed (22123) and an Activate on the
  # terminal (48901). The bind itself credits the terminal, once.
  test "Yes plays the spell without its effects" do
    {caster, _} = BindPrompt.ask(Caster.new(), @player, @terminal, 9, 0)
    id = open(caster)

    {caster, actions} =
      Caster.client_side_interaction(caster, id, :succeeded, @player, 20, world())

    assert :server_spell_go in opcodes(actions)
    refute Enum.any?(actions, &(elem(&1, 0) in [:unit_activated, :apply_aura]))
    assert BindPrompt.terminal(caster, id) == nil
  end
end
