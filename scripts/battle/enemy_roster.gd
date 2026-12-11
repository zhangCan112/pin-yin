class_name EnemyRoster
extends RefCounted
## 关卡怪物编排（纯逻辑、无节点依赖）。
## 配置 enemy_tiers 按弱→强分档，每档是一个怪物池；一局的第 N 关从第 N 档里出一个。
## 取哪个由局号轮换决定：同一档的怪物轮完一遍才会重复，所以连着玩每局都是新面孔，
## 且关数越靠后怪越强。配置没有分档时退回固定的 enemies 出场顺序。

static func build(config: Dictionary, session_no: int = 0) -> Array:
	var tiers: Variant = config.get("enemy_tiers", [])
	if tiers is Array and not (tiers as Array).is_empty():
		var out: Array = []
		for t: Variant in (tiers as Array):
			if not (t is Dictionary):
				continue
			var pool: Variant = (t as Dictionary).get("enemies", [])
			if pool is Array and not (pool as Array).is_empty() and ((pool as Array)[0] is Dictionary):
				var enemies: Array = pool
				out.append(enemies[_posmod(session_no, enemies.size())].duplicate(true))
		if not out.is_empty():
			return out
	var legacy: Variant = config.get("enemies", [])
	if legacy is Array:
		return (legacy as Array).duplicate(true)
	return []


static func _posmod(a: int, n: int) -> int:
	return ((a % n) + n) % n
