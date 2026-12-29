defmodule BezgelorWorld.Zone.SpringTrap do
  @moduledoc """
  A trap that lies in the ground until it is set off, springs up, stands, and lies down again
  when its rest is over. The poses and times are the Ruins of Kel Voreth's Bone Cages
  (`BezgelorWorld.Scripts.RuinsOfKelVoreth`), which share them with any other trap that stands
  up and goes back into the ground.

  The cage's model (PRP_Bones_EnvironmentHazard_Trap_000) plays three animations, each held
  through an Emotes row (`Emotes.tbl`): Default_Ready (151) is the trap lying in the ground,
  held by Emotes row 157, Default_Birth (1334, 1.2 s) springs it up, played by Emotes row 276,
  and Default_Stand (150) stands. A community tester: the cages lie in the ground in retail.

    * **Buried** (`buried/0`): the trap in the ground, StandState 7 with Emotes row 157.
    * **Springing** (`spring/0`): the spring's animation, StandState 7 with Emotes row 276, for
      `spring_ms/0`.
    * **Up** (`up/0`): standing, StandState 3 with no emote, until `rest_ms/0` after the trap was
      set off.
    * **Buried again**: the rest is over, and the trap is ready (`pose/1` from `rest_ms/0` on).

  `pose/1` answers the pose at an elapsed time; a zone that cares only about the transitions
  compares the elapsed time with the times themselves. Pure: no state, no clock.
  """

  @buried {7, 157}
  @spring {7, 276}
  @up {3, 0}
  @spring_ms 1_200
  @rest_ms 25_000

  @typedoc "A pose: the StandState and the Emotes row whose animation it holds (0: none)."
  @type pose :: {0..255, 0..65_535}

  @doc "The trap in the ground: StandState 7, holding Emotes row 157."
  @spec buried() :: pose()
  def buried, do: @buried

  @doc "The spring's animation: StandState 7, playing Emotes row 276."
  @spec spring() :: pose()
  def spring, do: @spring

  @doc "The trap standing sprung: StandState 3, no emote."
  @spec up() :: pose()
  def up, do: @up

  @doc "How long the spring takes, in milliseconds."
  @spec spring_ms() :: pos_integer()
  def spring_ms, do: @spring_ms

  @doc "How long a spent trap rests before it is ready again, in milliseconds."
  @spec rest_ms() :: pos_integer()
  def rest_ms, do: @rest_ms

  @doc """
  The trap's pose `elapsed_ms` after it was set off: `spring/0` for the first `spring_ms/0`,
  `up/0` until `rest_ms/0`, and `buried/0` from then on.
  """
  @spec pose(non_neg_integer()) :: pose()
  def pose(elapsed_ms) when is_integer(elapsed_ms) and elapsed_ms >= 0 do
    cond do
      elapsed_ms < @spring_ms -> @spring
      elapsed_ms < @rest_ms -> @up
      true -> @buried
    end
  end
end
