extends SceneTree
## Makes the ROUGH PLACEHOLDER sounds in assets/audio/placeholder/. Not final audio.
## Everything is computed (noise + decaying tones), nothing is recorded or downloaded.
## Same seed -> same files. Run from the project folder:
##   Godot --headless --path . --script res://assets/audio/tools/make_placeholders.gd

const OUT := "res://assets/audio/placeholder/"
const RATE := 44100
const WIND_SECONDS := 16.0
const WIND_BLEND := 2.0

var _rng := RandomNumberGenerator.new()


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	for i in range(1, 6):
		_rng.seed = 100 + i
		_save("chop_%d" % i, _chop(), 0.7)
	for i in range(1, 3):
		_rng.seed = 200 + i
		_save("tree_fall_%d" % i, _tree_fall(), 0.8)
	for i in range(1, 4):
		_rng.seed = 300 + i
		_save("pickup_%d" % i, _pickup(), 0.5)
	for i in range(1, 7):
		_rng.seed = 400 + i
		_save("step_grass_%d" % i, _step_grass(), 0.5)
	_rng.seed = 500
	_save("ui_click_1", _ui_click(), 0.4)
	_save("ui_error_1", _ui_error(), 0.5)
	_rng.seed = 600
	_save("wind_loop", _wind(), 0.5, false)
	quit()


# ---------------------------------------------------------------- the sounds

func _chop() -> PackedFloat32Array:
	var b := _silence(0.45)
	var size := _rng.randf_range(0.88, 1.12)
	_noise(b, 0.0, 0.004, 5000.0, 0.7, 0.9)                    # blade hits
	_noise(b, 0.0, 0.03, 1500.0 * size, 1.2, 0.8)              # wood splits
	for m in [[175.0, 0.055, 1.0], [410.0, 0.035, 0.6], [780.0, 0.022, 0.35], [1330.0, 0.012, 0.2]]:
		_tone(b, 0.0, m[0] * size, m[0] * size * 0.94, m[1], m[2])
	for i in _rng.randi_range(2, 4):                           # chips land
		_noise(b, _rng.randf_range(0.09, 0.3), 0.007, _rng.randf_range(2200, 4200), 3.0, _rng.randf_range(0.05, 0.14))
	return b


func _tree_fall() -> PackedFloat32Array:
	var b := _silence(4.0)
	var hit := _rng.randf_range(2.0, 2.3)
	var t := 0.0
	while t < hit - 0.25:                                      # cracks, faster and faster
		var k := t / hit
		_noise(b, t, _rng.randf_range(0.006, 0.02), _rng.randf_range(600, 2000), 3.0, lerpf(0.2, 0.7, k))
		_tone(b, t, _rng.randf_range(220, 420), 200.0, 0.03, lerpf(0.1, 0.35, k))
		t += _rng.randf_range(0.5, 1.0) * lerpf(0.3, 0.05, k)
	_swell(b, 0.7, hit, hit + 0.5, 1800.0, 0.7)                # leaves rush through the air
	_tone(b, hit, 72.0, 38.0, 0.22, 1.5)                       # trunk hits the ground
	_noise(b, hit, 0.09, 260.0, 0.8, 1.6)
	_tone(b, hit + 0.24, 60.0, 40.0, 0.12, 0.6)                # small bounce
	_noise(b, hit + 0.24, 0.06, 300.0, 0.8, 0.6)
	_noise(b, hit + 0.02, 0.45, 2600.0, 0.7, 0.45)             # branches and leaves settle
	return b


func _pickup() -> PackedFloat32Array:
	var b := _silence(0.3)
	var f := 430.0 * _rng.randf_range(0.94, 1.06)
	_noise(b, 0.0, 0.04, 1800.0, 0.7, 0.3)
	_tone(b, 0.005, f, f, 0.035, 0.7)
	_tone(b, 0.085, f * 1.5, f * 1.5, 0.05, 0.8)
	_tone(b, 0.085, f * 3.0, f * 3.0, 0.02, 0.2)
	return b


func _step_grass() -> PackedFloat32Array:
	var b := _silence(0.36)
	_tone(b, 0.0, 95.0, 60.0, 0.03, 0.35)
	_noise(b, 0.0, 0.035, _rng.randf_range(700, 1000), 0.8, 0.6)
	var toe := _rng.randf_range(0.08, 0.12)
	_noise(b, toe, 0.045, _rng.randf_range(1600, 2400), 0.8, 0.45)
	for i in 14:                                               # single blades
		_noise(b, _rng.randf_range(0.0, 0.2), 0.004, _rng.randf_range(2500, 5000), 2.0, _rng.randf_range(0.05, 0.22))
	return b


func _ui_click() -> PackedFloat32Array:
	var b := _silence(0.09)
	_noise(b, 0.0, 0.002, 3000.0, 1.0, 0.3)
	_tone(b, 0.0, 900.0, 820.0, 0.012, 0.8)
	return b


func _ui_error() -> PackedFloat32Array:
	var b := _silence(0.36)
	for k in [[0.0, 235.0], [0.13, 176.0]]:
		_tone(b, k[0], k[1], k[1] * 0.96, 0.05, 0.9)
		_tone(b, k[0], k[1] * 2.4, k[1] * 2.3, 0.02, 0.25)
	return b


## The slow changes repeat exactly once per loop, and the last two seconds are blended into
## the start, so the end runs into the beginning without a click.
func _wind() -> PackedFloat32Array:
	var n := int(WIND_SECONDS * RATE)
	var blend := int(WIND_BLEND * RATE)
	var raw := PackedFloat32Array()
	raw.resize(n + blend)
	var low := 0.0
	var low2 := 0.0
	var hiss := 0.0
	for i in raw.size():
		var a := TAU * float(i) / n
		var gust := 0.55 + 0.25 * sin(a) + 0.15 * sin(3.0 * a + 1.3) + 0.05 * sin(7.0 * a + 0.4)
		var x := _rng.randf_range(-1.0, 1.0)
		var k := 1.0 - exp(-TAU * lerpf(180.0, 650.0, gust) / RATE)
		low += k * (x - low)
		low2 += k * (low - low2)
		hiss += 0.35 * (x - hiss)
		raw[i] = low2 * (0.35 + gust) + (hiss - low) * 0.035 * gust * gust
	var b := raw.slice(0, n)
	for i in blend:
		var w := float(i) / blend * PI * 0.5
		b[i] = raw[i] * sin(w) + raw[n + i] * cos(w)
	return b


# ---------------------------------------------------------------- building blocks

func _silence(seconds: float) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(int(seconds * RATE))
	return b


## A tone sliding from one pitch to another and dying away.
func _tone(b: PackedFloat32Array, at: float, from_hz: float, to_hz: float, decay: float, gain: float) -> void:
	var start := int(at * RATE)
	var phase := 0.0
	for i in mini(int(decay * 8.0 * RATE), b.size() - start):
		var t := float(i) / RATE
		phase += TAU * lerpf(to_hz, from_hz, exp(-t / decay)) / RATE
		b[start + i] += sin(phase) * exp(-t / decay) * minf(t / 0.001, 1.0) * gain


## A burst of noise around one pitch. Higher q = narrower.
func _noise(b: PackedFloat32Array, at: float, decay: float, hz: float, q: float, gain: float) -> void:
	var start := int(at * RATE)
	var f := 2.0 * sin(PI * hz / RATE)
	var low := 0.0
	var band := 0.0
	for i in mini(int(decay * 8.0 * RATE), b.size() - start):
		low += f * band
		band += f * (_rng.randf_range(-1.0, 1.0) - low - band / q)
		b[start + i] += band * exp(-float(i) / RATE / decay) * gain


## Noise that grows until `peak` and is gone at `end`.
func _swell(b: PackedFloat32Array, from: float, peak: float, end: float, hz: float, gain: float) -> void:
	var f := 2.0 * sin(PI * hz / RATE)
	var low := 0.0
	var band := 0.0
	for i in range(int(from * RATE), int(end * RATE)):
		var t := float(i) / RATE
		var e := pow((t - from) / (peak - from), 2.0) if t < peak else 1.0 - (t - peak) / (end - peak)
		low += f * band
		band += f * (_rng.randf_range(-1.0, 1.0) - low - band / 0.7)
		b[i] += band * e * gain


func _save(sound: String, b: PackedFloat32Array, peak: float, fade := true) -> void:
	var mean := 0.0
	for v in b: mean += v
	mean /= b.size()
	var top := 0.0
	for v in b: top = maxf(top, absf(v - mean))
	var tail := int(0.02 * RATE)
	var bytes := PackedByteArray()
	bytes.resize(b.size() * 2)
	for i in b.size():
		var g := 1.0
		if fade:
			g = minf(1.0, minf(i / 30.0, float(b.size() - 1 - i) / tail))
		bytes.encode_s16(i * 2, roundi((b[i] - mean) / top * peak * g * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.data = bytes
	var err := w.save_to_wav(OUT + sound + ".wav")
	print("%s %.2fs err=%d" % [sound, float(b.size()) / RATE, err])
