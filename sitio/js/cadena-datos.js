/**
 * ALMA — Datos reales de la cadena de compilación.
 * Generado por herramientas/generar-cadena.mjs con Alma 0.1.0. No editar a mano.
 */

window.CADENA_ALMA = {
  "version": "Alma 0.1.0",
  "programa": "funcion principal()\n    imprimir(\"Hola, Alma\")\nfin\n",
  "tokens": [
    {
      "linea": 1,
      "columna": 1,
      "tipo": "kw_funcion",
      "lexema": "funcion"
    },
    {
      "linea": 1,
      "columna": 9,
      "tipo": "identificador",
      "lexema": "principal"
    },
    {
      "linea": 1,
      "columna": 18,
      "tipo": "paren_izq",
      "lexema": "("
    },
    {
      "linea": 1,
      "columna": 19,
      "tipo": "paren_der",
      "lexema": ")"
    },
    {
      "linea": 2,
      "columna": 1,
      "tipo": "nueva_linea",
      "lexema": ""
    },
    {
      "linea": 2,
      "columna": 5,
      "tipo": "sangria",
      "lexema": ""
    },
    {
      "linea": 2,
      "columna": 5,
      "tipo": "identificador",
      "lexema": "imprimir"
    },
    {
      "linea": 2,
      "columna": 13,
      "tipo": "paren_izq",
      "lexema": "("
    },
    {
      "linea": 2,
      "columna": 14,
      "tipo": "lit_texto",
      "lexema": "\"Hola, Alma\""
    },
    {
      "linea": 2,
      "columna": 26,
      "tipo": "paren_der",
      "lexema": ")"
    },
    {
      "linea": 3,
      "columna": 1,
      "tipo": "nueva_linea",
      "lexema": ""
    },
    {
      "linea": 3,
      "columna": 1,
      "tipo": "desangria",
      "lexema": ""
    },
    {
      "linea": 3,
      "columna": 1,
      "tipo": "kw_fin",
      "lexema": "fin"
    },
    {
      "linea": 4,
      "columna": 1,
      "tipo": "nueva_linea",
      "lexema": ""
    },
    {
      "linea": 4,
      "columna": 1,
      "tipo": "fin_de_archivo",
      "lexema": ""
    }
  ],
  "ast": {
    "etiqueta": "programa",
    "hijos": [
      {
        "etiqueta": "funcion principal",
        "hijos": [
          {
            "etiqueta": "params",
            "hijos": []
          },
          {
            "etiqueta": "bloque",
            "hijos": [
              {
                "etiqueta": "expr",
                "hijos": [
                  {
                    "etiqueta": "llamar imprimir",
                    "hijos": [
                      {
                        "etiqueta": "\"Hola, Alma\"",
                        "hijos": [],
                        "literal": true
                      }
                    ]
                  }
                ]
              }
            ]
          }
        ]
      }
    ]
  },
  "ir": {
    "nombre": "m0.principal",
    "registros": 3,
    "instrucciones": [
      {
        "op": "literal",
        "texto": "r0 = literal \"Hola, Alma\"",
        "clave": "texto:Hola, Alma"
      },
      {
        "op": "llamar",
        "texto": "r1 = llamar imprimir(r0)",
        "clave": "llamar:imprimir"
      },
      {
        "op": "liberar",
        "texto": "liberar r0",
        "clave": null
      },
      {
        "op": "liberar",
        "texto": "liberar r1",
        "clave": null
      },
      {
        "op": "literal",
        "texto": "r2 = literal nulo",
        "clave": null
      },
      {
        "op": "retornar",
        "texto": "retornar r2",
        "clave": null
      }
    ]
  },
  "maquina": {
    "formato": "PE32+",
    "arquitectura": "x86-64 (AMD64, 0x8664)",
    "tamano": 7680,
    "secciones": [
      {
        "nombre": ".text",
        "tamano": 1132
      },
      {
        "nombre": ".rdata",
        "tamano": 860
      },
      {
        "nombre": ".data",
        "tamano": 4112
      }
    ],
    "importaciones": [
      {
        "dll": "KERNEL32.dll",
        "nombre": "GetStdHandle"
      },
      {
        "dll": "KERNEL32.dll",
        "nombre": "WriteFile"
      },
      {
        "dll": "KERNEL32.dll",
        "nombre": "ExitProcess"
      }
    ],
    "entrada": [
      {
        "desplazamiento": 0,
        "bytes": [
          "55"
        ],
        "texto": "push rbp"
      },
      {
        "desplazamiento": 1,
        "bytes": [
          "48",
          "89",
          "E5"
        ],
        "texto": "mov rbp, rsp"
      },
      {
        "desplazamiento": 4,
        "bytes": [
          "48",
          "81",
          "EC",
          "20",
          "00",
          "00",
          "00"
        ],
        "texto": "sub rsp, 0x20"
      },
      {
        "desplazamiento": 11,
        "bytes": [
          "E8",
          "0F",
          "00",
          "00",
          "00"
        ],
        "texto": "call principal"
      },
      {
        "desplazamiento": 16,
        "bytes": [
          "E8",
          "54",
          "02",
          "00",
          "00"
        ],
        "texto": "call vaciar"
      },
      {
        "desplazamiento": 21,
        "bytes": [
          "31",
          "C9"
        ],
        "texto": "xor ecx, ecx"
      },
      {
        "desplazamiento": 23,
        "bytes": [
          "FF",
          "15",
          "3B",
          "10",
          "00",
          "00"
        ],
        "texto": "call [ExitProcess]",
        "importacion": "ExitProcess"
      },
      {
        "desplazamiento": 29,
        "bytes": [
          "0F",
          "0B"
        ],
        "texto": "ud2"
      }
    ],
    "principal": [
      {
        "desplazamiento": 31,
        "bytes": [
          "55"
        ],
        "texto": "push rbp"
      },
      {
        "desplazamiento": 32,
        "bytes": [
          "48",
          "89",
          "E5"
        ],
        "texto": "mov rbp, rsp"
      },
      {
        "desplazamiento": 35,
        "bytes": [
          "48",
          "81",
          "EC",
          "50",
          "00",
          "00",
          "00"
        ],
        "texto": "sub rsp, 0x50"
      }
    ]
  },
  "salida": "Hola, Alma"
};
