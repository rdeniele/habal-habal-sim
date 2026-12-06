class_name Tuning
extends RefCounted
## Numbers you can tweak for how the game feels. (Prices are in economy.gd, motors.gd,
## upgrades.gd and homes.gd.)

# --- Jumping on foot ----------------------------------------------------------
const JUMP_SPEED := 6.5          # upward speed at takeoff (bigger = higher)
const JUMP_CROUCH_TIME := 0.09   # the little dip before leaving the ground
const JUMP_LAND_TIME := 0.24     # the squash after landing
const JUMP_LAND_SLOW := 0.55     # walking speed while landing (1.0 = no slowdown)

# --- Motorcycle hop -----------------------------------------------------------
const BIKE_HOP_SPEED := 5.0      # upward speed of the hop
const BIKE_HOP_COOLDOWN := 0.35  # seconds after landing before the next hop
const BIKE_HOP_WITH_PASSENGER := false
const BIKE_AIR_STEER := 0.35     # how much you can still turn in the air
const BIKE_AIR_TILT := 0.045     # nose up while rising, down while falling
const BIKE_AIR_CONTROL := 0.16   # extra tilt from gas (nose up) / brake (nose down), radians
const BIKE_SQUASH := 0.05        # how far the suspension sinks per m/s of landing speed
const BIKE_LAND_LEAN := 0.07     # how far the rider leans forward per m/s of landing speed

# --- Crashes and ragdoll ------------------------------------------------------
# Speeds are in meters per second (x 3.6 = km/h).
const RAGDOLL_CRASH_SPEED := 8.5     # hitting a wall / car / person slower than this: no ragdoll
const RAGDOLL_CAR_SPEED := 4.0       # a car moving slower than this only nudges you
const RAGDOLL_LAND_SPEED := 14.0     # falling faster than this when landing throws you off
const RAGDOLL_LAND_TILT := 0.7       # landing with the nose this far up/down (radians) too
const RAGDOLL_TIME := 2.8            # seconds from the crash until you're standing again
const RAGDOLL_SKIP_AFTER := 0.8      # after this, Space gets you up
const BIKE_FLIP_AFTER := 0.5         # air time before gas/brake can flip the bike (big jumps only)
const BIKE_FLIP_RATE := 4.2          # radians per second
const CRASH_PASSENGER_FEE := 100     # pesos for your passenger's treatment
const CRASH_PASSENGER_HOURS := 0.5   # in-game hours lost helping them

# --- Ragdoll feel (0..1) ------------------------------------------------------
const RAGDOLL_JOINT_SOFTNESS := 0.25 # how firmly joint limits push back (1 = stiff snap)
const RAGDOLL_TENSION := 0.02        # muscles holding arms and legs out (0 = wet noodle)
const RAGDOLL_BOUNCE := 0.28         # how much a hard hit on the ground bounces

# --- Doors & rooms ------------------------------------------------------------
const DOOR_RADIUS := 2.2             # how close to a door you must be to see "[E]  Sulod"
const DOOR_FADE := 0.35              # seconds to fade to black going in or out (and back)
const ENTERABLE_SHOPS := 4           # city shops near home you can walk into (sari-sari / karinderya)

# --- House edit mode ----------------------------------------------------------
const HOUSE_GRID := 0.25             # furniture snaps to this grid (meters)
const HOUSE_FURNITURE_PRICE_SCALE := 0.25   # house furniture costs this much of the mall price
