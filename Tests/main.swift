// Prueba rápida: swiftc App/LRC.swift Tests/main.swift -o t && ./t
let sample = """
[ar:Prueba]
[00:10.50] uno
[00:05.00][00:20.250] coro
[01:00]
"""
let lines = LRC.parse(sample)
precondition(lines.map(\.time) == [5, 10.5, 20.25, 60], "tiempos: \(lines)")
precondition(lines.map(\.text) == ["coro", "uno", "coro", ""], "textos: \(lines)")
precondition(LRC.index(in: lines, at: 0) == nil)
precondition(LRC.index(in: lines, at: 5) == 0)
precondition(LRC.index(in: lines, at: 19) == 1)
precondition(LRC.index(in: lines, at: 999) == 3)
precondition(LRC.index(in: [], at: 3) == nil)
print("Pruebas del lector de letras: OK")
