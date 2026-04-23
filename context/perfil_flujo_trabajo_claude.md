# Perfil de Flujo de Trabajo — Juan Fernando Rivas
**Empresa:** SU Capital / R&G Capital SAS  
**Email:** jrivas@sucapital.com.co  
**Carpeta principal:** `D:\OneDrive - R&G CAPITAL SAS\Documents\1. STRUKTURA-SUCAPITAL\Operaciones`  
**Actualizado:** 2026-04-14

---

## Negocio Core
**Compra de cartera al descuento (Factoring)**  
Intermediación en la compra de facturas a compradores (inversionistas) con descuento. Los corredores registran las operaciones de cada comprador.

---

## Estructura de Archivos Actual

### Archivos Maestros (raíz de la carpeta)

| Archivo | Rol |
|---|---|
| `Maestro Operaciones v0.xlsx / .xlsm` | Archivo maestro central — consolida todo |
| `Registro_Operaciones_Template_PowerQuery.xlsx` | Registro de operaciones con Power Query (fuente de disponibilidad por comprador) |
| `Copy of Registro_Operaciones_Template_PowerQuery.xlsx` | Copia de trabajo del anterior |
| `Registro_Operaciones_Template.xlsx` | Versión sin Power Query |
| `Archivo de asignacion de tracnhes limpio.xlsx` | Asignación de tranches a compradores |
| `Movimeintos clientes y aplicaciones.xlsx` | Movimientos de clientes y aplicaciones de dinero |

### Carpetas por Comprador (Inversionista)
Cada comprador tiene su propia carpeta con sus operaciones individuales:
- `CI HUNIMAR/`
- `Cornelio Rodriguez/`
- `FMI SOLUTIONS/`
- `MRI/`
- `sociedad epar/`

Dentro de cada carpeta hay subcarpetas por operación (fecha o número), cada una con:
- Archivo `.xlsx` de la operación específica
- Archivo `.pdf` del resumen/liquidación
- Documentos legales (endosos, contratos, notificaciones) en PDF y ZIP

---

## Flujo de Trabajo Actual
```
Corredor registra operación
        ↓
Archivo de trabajo del corredor (xlsx por operación, en carpeta del comprador)
        ↓
Maestro Operaciones / Power Query consolida
        ↓
Disponibilidad por comprador actualizada
```

---

## Proyecto Web en Desarrollo
- **Herramienta:** Claude Code + Visual Studio Code
- **Objetivo:** Reemplazar el flujo Excel en una aplicación web
- **Funcionalidades:**
  - El corredor registra operaciones directo en la web (reemplaza xlsx por operación)
  - Dashboard de disponibilidad por comprador (reemplaza Power Query)
  - Exportación de reportes y liquidaciones

---

## Vocabulario Clave
- **Comprador / Inversionista:** Quien pone el dinero para comprar facturas (CI HUNIMAR, Cornelio Rodriguez, etc.)
- **Corredor:** El intermediario que registra y gestiona las operaciones
- **Disponibilidad:** Cuánto dinero tiene disponible cada comprador para nuevas operaciones
- **Tranche:** Porción de inversión asignada a un comprador
- **Operación:** Compra de una factura específica (registrada en xlsx + documentos)
- **Dinero nuevo vs. disponibilidad:** Una operación puede usar capital nuevo del comprador o su disponibilidad acumulada

---

## Notas para Claude
- Al mencionar "el archivo de trabajo" → archivo xlsx de una operación puntual en la carpeta del comprador
- Al mencionar "el registro de operaciones" → `Registro_Operaciones_Template_PowerQuery.xlsx`
- Al mencionar "el maestro" → `Maestro Operaciones v0.xlsx`
- La lógica de Power Query debe documentarse y migrarse a la web app
