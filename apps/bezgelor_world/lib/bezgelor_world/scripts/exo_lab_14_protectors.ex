defmodule BezgelorWorld.Scripts.ExoLab14Protectors do
  @moduledoc """
  Exo-Lab 14 in Algoroc: the Eldan Protectors walk their beats. Jabbithole's users saw Eldan Protector Mark I (36639)
  at four places along the corridor of the Eldan Cages (y -1226; about (5165, -4199), (5167, -4214), (5169, -4224)) and
  Eldan Protector Mark II (23850) at four along the upper floor (y -1207; about (5106, -4189), (5100, -4202),
  (5100, -4218), (5096, -4237)); a client test saw a Mark I walking by the cages. Each stands in `designed_scenery.json`
  at the start of its beat and walks it there and back at a walk (2 m/s). The beats join the places Jabbithole saw
  each one, on the floor of the client's geometry (about -1226.6 in the corridor; upstairs -1207.43 in the north and
  -1207.8 from the third place on); the order and the speed are designed.

  Only a Protector inside the lab walks: the two creatures may stand elsewhere (a path mission puts a Mark II on the
  surface).
  """
  use BezgelorWorld.Script, creature: [36_639, 23_850]

  alias BezgelorWorld.Script.Context

  @lab {5110.0, -1215.0, -4215.0}
  @lab_radius 90.0
  @speed 2.0

  @beats %{
    36_639 => [
      {5165.0, -1226.56, -4199.0},
      {5167.0, -1226.61, -4214.0},
      {5169.0, -1226.51, -4224.0}
    ],
    23_850 => [
      {5106.0, -1207.43, -4189.0},
      {5100.0, -1207.43, -4202.0},
      {5100.0, -1207.8, -4218.0},
      {5096.0, -1207.8, -4237.0}
    ]
  }

  def beats, do: @beats

  @impl true
  def on_add_to_map(ctx) do
    with %{creature_id: id, position: {_, y, _} = at} <- Context.owner(ctx),
         [_ | _] = beat <- Map.get(@beats, id),
         true <- y < -1190.0 and Context.distance(at, @lab) <= @lab_radius do
      [{:patrol, :self, beat, speed: @speed, mode: :back_and_forth}]
    else
      _ -> :ok
    end
  end
end
