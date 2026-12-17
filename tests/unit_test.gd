class_name UnitTest
extends RefCounted
## Base class for tests. Every method whose name starts with "test_" is a case.
## GDScript has no exceptions, so checks record failures instead of throwing;
## a case passes when it records none.

var _failures: Array[String] = []


func check(condition: bool, message: String = "check failed") -> void:
	if not condition:
		_failures.append(message)


func check_eq(actual: Variant, expected: Variant, message: String = "") -> void:
	if actual != expected:
		_failures.append("%s expected %s, got %s" % [message, str(expected), str(actual)])


func _reset() -> void:
	_failures.clear()


func _take_failures() -> Array[String]:
	var f := _failures.duplicate()
	_failures.clear()
	return f
