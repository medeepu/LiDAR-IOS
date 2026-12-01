# Material database

SiteScan ships with 281 materials plus "Unknown", in 14 categories. This page covers the 65 core materials; the other 216 (thickness variants, more glass, metals, doors, windows, floors and roofs, industrial and warehouse, healthcare, lifts and shafts, and more objects) are in [materials-extended.md](materials-extended.md). Each one has a loss per pass in dB at 2.4, 5 and 6 GHz, a typical thickness, an ITU-R P.2040 material class (where one applies), its sources, and a published measurement to compare against where one exists. Every project gets its own copy. The surveyor can edit any value, add custom materials, and export or import whole libraries (JSON, or CSV for spreadsheets) so an organisation can keep one calibrated library across projects.

## How the numbers are built

1. **5 GHz planning value (the anchor).** Where planning tools document their defaults, the anchor matches them. Hamina lists drywall 3 dB, heavy drywall 5 dB, brick 5 dB, concrete 15 dB and wooden door 5 dB at 5 GHz. Ekahau's interior glass default is 1 dB and its dry wall is about 3 dB. Low-E glass follows the 3GPP TR 38.901 "IRR glass" model (about 25 dB at 5.5 GHz). Every other material uses a value in the range commonly found across vendor design guides and tool libraries, labelled **IND**. Those are judgement calls, not single-source numbers.
2. **2.4 and 6 GHz.** These are derived from the 5 GHz anchor with the frequency curve of the material's ITU-R P.2040 class at its typical thickness. It's the same idea Hamina documents (a 5 GHz anchor plus an ITU-based curve per material). The curve comes from the P.2040 single-slab model: Table 3 permittivity and conductivity, normal incidence, power sum of internal reflections. Materials with no ITU class use a stated generic curve. Metal and shielding are flat. Water-bearing objects (people, plants, tanks) use ×0.65 at 2.4 GHz and ×1.1 at 6 GHz. That generic curve is a guess.
3. **Thickness.** For concrete, brick, block, stone and solid wood, loss scales linearly with the wall's measured thickness relative to the typical thickness, capped at 0.5× to 2×. This is a planning simplification.
4. **Physics reference.** The app also shows the raw P.2040 slab-model loss at the typical thickness. Solid-slab physics usually comes out above the planning value for real walls with studs, voids and cavities, and NIST's solid lab samples come out higher still. Planning tools tune toward the lower, real-wall numbers, and so does this catalog. The calibration walk on the roadmap is how a site gets its own measured values.

## Sources

| Key | Source |
|---|---|
| ITU | ITU-R P.2040-3 (08/2023), *Effects of building materials and structures on radiowave propagation above about 100 MHz*, Table 3 and the slab transmission model. Table values cross-checked against MathWorks `buildingMaterialPermittivity` documentation. |
| 3GPP | 3GPP TR 38.901, Table 7.4.3-1, O2I building penetration loss: standard glass 2+0.2f, IRR glass 23+0.3f, concrete 5+4f, wood 4.85+0.12f dB (f in GHz). |
| NIST | NIST IR 6055, W. C. Stone (1997), *Electromagnetic Signal Attenuation in Construction Materials*. Lab measurements, as tabulated per Wi-Fi channel by Wi-Fi Vitae, "Wall Attenuation" (2021). |
| HAM | Hamina Network Planner documentation, "Walls" (docs.hamina.com/planner/simulation/walls): 5 GHz defaults and the ITU-curve band scaling. |
| EKA | Ekahau AI Pro defaults as reported by Ahfibit, "Ekahau Wall Calibration" (2023). |
| IND | Industry-typical planning value. Within the range commonly used across vendor design guides and planning-tool libraries, but not traceable to one published table. |

Vendor libraries (Ekahau, iBwave, Hamina, Cisco) are proprietary and change between versions. This catalog doesn't copy them. It matches their published or reported defaults where those are public, and stays within their usual ranges elsewhere.

## ITU-R P.2040 Table 3 coefficients used

ε′ = a·f^b, σ = c·f^d (S/m), f in GHz.

| Class | a | b | c | d | Fit range (GHz) |
|---|---|---|---|---|---|
| Concrete | 5.24 | 0 | 0.0462 | 0.7822 | 1–100 |
| Brick | 3.91 | 0 | 0.0238 | 0.16 | 1–10 |
| Plasterboard | 2.73 | 0 | 0.0085 | 0.9395 | 1–100 |
| Wood | 1.99 | 0 | 0.0047 | 1.0718 | 0.001–100 |
| Glass | 6.31 | 0 | 0.0036 | 1.3394 | 0.1–100 |
| Ceiling board | 1.48 | 0 | 0.0011 | 1.0750 | 1–100 |
| Chipboard | 2.58 | 0 | 0.0217 | 0.78 | 1–100 |
| Plywood | 2.71 | 0 | 0.33 | 0 | 1–40 |
| Marble | 7.074 | 0 | 0.0055 | 0.9262 | 1–60 |
| Floorboard | 3.66 | 0 | 0.0044 | 1.3515 | 50–100 (extrapolated for Wi-Fi) |
| Metal | 1 | 0 | 10⁷ | 0 | 1–100 |

## The catalog

Values are dB per pass, rounded to 0.5 dB. "Band curve" is how the 2.4 and 6 GHz values were derived from 5 GHz.

### Gypsum & boards

| ID | Material | Typical thickness | 2.4 GHz | 5 GHz | 6 GHz | Band curve | ITU-R P.2040 slab model (2.4 / 5 / 6) | Sources | Published measurement |
|---|---|---|---|---|---|---|---|---|---|
| `drywall` | Drywall, single layer on studs | 2.5 cm | 2 | 3 | 3.5 | ITU plasterboard | 1.0 / 1.6 / 1.8 | HAM, EKA, ITU | NIST: drywall panel about 1 dB at 2.4/5/6 GHz |
| `drywall_heavy` | Drywall, double layer / heavy | 5 cm | 3 | 5 | 5.5 | ITU plasterboard | 1.5 / 2.6 / 3.0 | HAM, ITU |  |
| `drywall_insulated` | Drywall with insulation (acoustic) | 5 cm | 3.5 | 6 | 7 | ITU plasterboard | 1.5 / 2.6 / 3.0 | IND, ITU |  |
| `drywall_foil` | Drywall with foil-backed insulation | 5 cm | 20 | 20 | 20 | generic | – | IND |  |
| `gypsum_block` | Gypsum block wall | 8 cm | 3 | 6 | 7 | ITU plasterboard | 2.1 / 3.9 / 4.5 | IND, ITU |  |
| `plaster_lath` | Plaster on metal lath (older buildings) | 3 cm | 12 | 12 | 12 | generic | – | IND |  |
| `cubicle` | Cubicle / office partition (fabric) | 5 cm | 1 | 2 | 2 | ITU chipboard | 2.7 / 4.7 / 5.2 | IND, ITU |  |

### Concrete

| ID | Material | Typical thickness | 2.4 GHz | 5 GHz | 6 GHz | Band curve | ITU-R P.2040 slab model (2.4 / 5 / 6) | Sources | Published measurement |
|---|---|---|---|---|---|---|---|---|---|
| `concrete_100` | Concrete, 10 cm | 10 cm | 6 | 10 | 11 | ITU concrete | 8.1 / 14.0 / 15.7 | IND, ITU | NIST: concrete 102 mm, 15 / 22 / 25 dB (2.4 / 5 / 6 GHz) |
| `concrete` | Concrete, 20 cm | 20 cm | 8.5 | 15 | 17 | ITU concrete | 14.7 / 26.5 / 30.0 | HAM, ITU | NIST: concrete 203 mm, 29 / 48 / 54 dB |
| `concrete_300` | Concrete, 30 cm or more | 30 cm | 12 | 22 | 25 | ITU concrete | 21.3 / 39.0 / 44.2 | IND, ITU |  |
| `concrete_reinforced` | Reinforced concrete, 20 cm | 20 cm | 11 | 20 | 22.5 | ITU concrete | 14.7 / 26.5 / 30.0 | IND, 3GPP, ITU | NIST: reinforced concrete 203 mm, 31 / 55 / 63 dB |
| `concrete_precast` | Precast concrete panel | 15 cm | 8.5 | 15 | 17 | ITU concrete | 11.4 / 20.2 / 22.9 | IND, ITU |  |
| `block` | Concrete block (CMU, hollow) | 20 cm | 5.5 | 10 | 11.5 | ITU concrete | 14.7 / 26.5 / 30.0 | IND, ITU | NIST: masonry block 11 / 15 / 16 dB |
| `block_filled` | Concrete block, grout-filled | 20 cm | 8.5 | 15 | 17 | ITU concrete | 14.7 / 26.5 / 30.0 | IND, ITU |  |
| `aac_block` | Aerated concrete block (AAC) | 20 cm | 4.5 | 8 | 9 | ITU concrete | 14.7 / 26.5 / 30.0 | IND, ITU |  |

### Brick & stone

| ID | Material | Typical thickness | 2.4 GHz | 5 GHz | 6 GHz | Band curve | ITU-R P.2040 slab model (2.4 / 5 / 6) | Sources | Published measurement |
|---|---|---|---|---|---|---|---|---|---|
| `brick` | Brick, single leaf (11 cm) | 11 cm | 4.5 | 5 | 5 | ITU brick | 3.5 / 3.8 / 3.9 | HAM, ITU | NIST: brick 6 / 15 / 15 dB |
| `brick_double` | Brick, double leaf (23 cm) | 23 cm | 9 | 10 | 10 | ITU brick | 6.2 / 6.9 / 7.1 | IND, ITU |  |
| `brick_faced_concrete` | Brick-faced concrete | 30 cm | 11 | 20 | 22.5 | ITU concrete | 21.3 / 39.0 / 44.2 | IND, ITU | NIST: brick-faced concrete 18 / 41 / 48 dB |
| `brick_faced_block` | Brick-faced masonry block | 30 cm | 12.5 | 14 | 14.5 | ITU brick | 7.8 / 8.8 / 9.0 | IND, ITU | NIST: brick-faced masonry block 10 / 32 / 43 dB |
| `stone` | Natural stone wall | 40 cm | 10.5 | 18 | 20.5 | ITU marble | 5.0 / 8.6 / 9.7 | IND, ITU |  |
| `marble` | Marble / stone cladding | 3 cm | 5.5 | 6 | 6 | ITU marble | 2.1 / 2.3 / 2.4 | IND, ITU |  |
| `tile_wall` | Tiled wall (bathroom, on block) | 12 cm | 9 | 10 | 10 | ITU brick | 3.7 / 4.1 / 4.2 | IND, ITU |  |

### Wood

| ID | Material | Typical thickness | 2.4 GHz | 5 GHz | 6 GHz | Band curve | ITU-R P.2040 slab model (2.4 / 5 / 6) | Sources | Published measurement |
|---|---|---|---|---|---|---|---|---|---|
| `wood_wall` | Wooden wall / stud partition | 10 cm | 2 | 4 | 4.5 | ITU wood | 1.7 / 3.6 / 4.3 | IND, 3GPP, ITU |  |
| `wood_solid` | Solid timber / log wall | 20 cm | 3.5 | 8 | 9.5 | ITU wood | 3.1 / 7.0 / 8.4 | IND, ITU | NIST: dry lumber 38 mm, 3 / 4 / 4 dB |
| `plywood` | Plywood panel | 1.2 cm | 2 | 2 | 2 | ITU plywood | 4.8 / 4.6 / 4.5 | IND, ITU | NIST: plywood 6 mm, about 1 dB |
| `chipboard` | Chipboard / MDF panel | 2 cm | 2 | 3 | 3.5 | ITU chipboard | 1.4 / 2.2 / 2.4 | IND, ITU |  |

### Glass

| ID | Material | Typical thickness | 2.4 GHz | 5 GHz | 6 GHz | Band curve | ITU-R P.2040 slab model (2.4 / 5 / 6) | Sources | Published measurement |
|---|---|---|---|---|---|---|---|---|---|
| `glass` | Glass, single pane (6 mm) | 0.6 cm | 1.5 | 1.5 | 1.5 | ITU glass | 1.7 / 1.8 / 1.8 | EKA, 3GPP, ITU | NIST: glass 6 mm, 1 dB |
| `glass_partition` | Glass partition, laminated (10-12 mm) | 1.2 cm | 2.5 | 3 | 3 | ITU glass | 1.7 / 1.9 / 2.0 | IND, ITU |  |
| `glass_double` | Double glazing (insulated unit) | 2.4 cm | 3.5 | 4 | 4.5 | ITU glass | 1.8 / 2.2 / 2.4 | IND, ITU |  |
| `glass_coated` | Low-E / metal-coated glazing | 2.4 cm | 24 | 25 | 25.5 | generic | – | 3GPP, IND |  |
| `glass_tinted` | Tinted / reflective glass | 1.2 cm | 11 | 12 | 12.5 | ITU glass | 1.7 / 1.9 / 2.0 | IND, ITU |  |
| `glass_wired` | Wired (mesh) glass | 0.8 cm | 8 | 8 | 8 | generic | – | IND |  |
| `glass_block` | Glass block wall | 8 cm | 5 | 8 | 9 | ITU glass | 2.3 / 3.6 / 4.0 | IND, ITU |  |
| `glass_bulletproof` | Bullet-resistant glass | 4 cm | 7.5 | 10 | 11 | ITU glass | 2.0 / 2.6 / 2.8 | IND, ITU |  |

### Metal & shielding

| ID | Material | Typical thickness | 2.4 GHz | 5 GHz | 6 GHz | Band curve | ITU-R P.2040 slab model (2.4 / 5 / 6) | Sources | Published measurement |
|---|---|---|---|---|---|---|---|---|---|
| `metal` | Metal wall / sheet metal | 0.3 cm | 30 | 30 | 30 | generic | – | IND |  |
| `elevator` | Elevator shaft (steel / concrete) | 20 cm | 30 | 30 | 30 | generic | – | IND |  |
| `metal_cladding` | Metal sandwich panel / cladding | 10 cm | 25 | 25 | 25 | generic | – | IND |  |
| `metal_mesh` | Metal mesh / chain-link fence | 0.5 cm | 8 | 10 | 10.5 | generic | – | IND |  |
| `rf_shield` | RF-shielded room (Faraday) | 1 cm | 50 | 50 | 50 | generic | – | IND |  |

### Doors

| ID | Material | Typical thickness | 2.4 GHz | 5 GHz | 6 GHz | Band curve | ITU-R P.2040 slab model (2.4 / 5 / 6) | Sources | Published measurement |
|---|---|---|---|---|---|---|---|---|---|
| `door_wood` | Wooden door, hollow core | 4 cm | 1.5 | 3 | 3.5 | ITU wood | 0.8 / 1.6 / 1.9 | IND, ITU |  |
| `door_wood_solid` | Wooden door, solid / fire-rated | 5 cm | 2.5 | 5 | 6 | ITU wood | 1.0 / 2.0 / 2.3 | HAM, ITU |  |
| `door_glass` | Glass door | 1 cm | 2 | 2 | 2 | ITU glass | 1.7 / 1.9 / 1.9 | IND, ITU |  |
| `door_metal` | Metal door | 5 cm | 12 | 12 | 12 | generic | – | IND |  |
| `door_fire_steel` | Steel fire door | 6 cm | 15 | 15 | 15 | generic | – | IND |  |
| `door_roller` | Steel roller shutter | 1 cm | 25 | 25 | 25 | generic | – | IND |  |
| `door_elevator` | Elevator door | 2 cm | 25 | 25 | 25 | generic | – | IND |  |

### Windows

| ID | Material | Typical thickness | 2.4 GHz | 5 GHz | 6 GHz | Band curve | ITU-R P.2040 slab model (2.4 / 5 / 6) | Sources | Published measurement |
|---|---|---|---|---|---|---|---|---|---|
| `window_glass` | Window, single glazing | 0.6 cm | 2 | 2 | 2 | ITU glass | 1.7 / 1.8 / 1.8 | 3GPP, IND, ITU |  |
| `window_double` | Window, double glazing | 2.4 cm | 3.5 | 4 | 4.5 | ITU glass | 1.8 / 2.2 / 2.4 | IND, ITU |  |
| `window_coated` | Window, low-E / tinted (IRR) | 2.4 cm | 24 | 25 | 25.5 | generic | – | 3GPP, IND |  |

### Openings

| ID | Material | Typical thickness | 2.4 GHz | 5 GHz | 6 GHz | Band curve | ITU-R P.2040 slab model (2.4 / 5 / 6) | Sources | Published measurement |
|---|---|---|---|---|---|---|---|---|---|
| `air` | Open passage (no material) | 0 cm | 0 | 0 | 0 | generic | – | IND |  |

### Floors & ceilings

| ID | Material | Typical thickness | 2.4 GHz | 5 GHz | 6 GHz | Band curve | ITU-R P.2040 slab model (2.4 / 5 / 6) | Sources | Published measurement |
|---|---|---|---|---|---|---|---|---|---|
| `slab` | Floor slab, reinforced concrete | 20 cm | 14 | 25 | 28.5 | ITU concrete | 14.7 / 26.5 / 30.0 | IND, ITU |  |
| `slab_hollowcore` | Hollow-core concrete plank | 20 cm | 10 | 18 | 20.5 | ITU concrete | 14.7 / 26.5 / 30.0 | IND, ITU |  |
| `slab_metal_deck` | Steel deck with concrete topping | 15 cm | 35 | 35 | 35 | generic | – | IND |  |
| `slab_timber` | Timber floor / joists | 25 cm | 3.5 | 8 | 9.5 | ITU wood | 3.8 / 8.7 / 10.4 | IND, ITU |  |
| `ceiling_tile` | Suspended ceiling tile | 2 cm | 1 | 1 | 1 | ITU ceilingBoard | 0.2 / 0.3 / 0.3 | IND, ITU |  |

### Objects & clutter

| ID | Material | Typical thickness | 2.4 GHz | 5 GHz | 6 GHz | Band curve | ITU-R P.2040 slab model (2.4 / 5 / 6) | Sources | Published measurement |
|---|---|---|---|---|---|---|---|---|---|
| `furniture_light` | Furniture (wood, fabric) | 50 cm | 1.5 | 3 | 3.5 | ITU wood | 7.3 / 17.2 / 20.5 | IND, ITU |  |
| `bookshelf` | Bookshelf / filing (full) | 40 cm | 3 | 6 | 7 | ITU chipboard | 18.2 / 33.9 / 38.5 | IND, ITU |  |
| `metal_furniture` | Metal cabinet / appliance | 60 cm | 15 | 15 | 15 | generic | – | IND |  |
| `server_rack` | Server rack (populated) | 100 cm | 20 | 20 | 20 | generic | – | IND, HAM |  |
| `refrigerator` | Refrigerator / freezer | 70 cm | 15 | 15 | 15 | generic | – | IND |  |
| `whiteboard` | Whiteboard (metal backed) | 2 cm | 6 | 6 | 6 | generic | – | IND |  |
| `mirror` | Mirror (silvered) | 0.6 cm | 6 | 6 | 6 | generic | – | IND |  |
| `water_tank` | Water tank / aquarium | 50 cm | 13 | 20 | 22 | generic | – | IND |  |
| `people` | Crowd of people | 30 cm | 2.5 | 4 | 4.5 | generic | – | IND |  |
| `plants` | Indoor plants / foliage | 50 cm | 1.5 | 2 | 2 | generic | – | IND, HAM |  |

