extends Resource
## What moves on the bay: who is at home when, where the cars drive, which lamps glitter.
## Packed by tools/aegean_terrace/pack.gd.

## Place in the table of homes, twice over, plus the circuit.
@export var homes: PackedInt32Array
## Three numbers each: one over the period in seconds, head start, share of it spent at home.
@export var hours: PackedFloat32Array
@export var routes: Array[PackedVector3Array]
## Seven numbers each: place, home, circuit, degrees across. Not a MultiMesh: this is packed without a window, where
## the engine keeps no instances, and the headset then draws whatever its memory held (a blue sheet to the horizon).
@export var glints: PackedFloat32Array
