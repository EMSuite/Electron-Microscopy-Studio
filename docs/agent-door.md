# The agent door

A local API through which an agent on the same Mac (Claude, Codex, a script) looks at what Electron Microscopy Studio's
windows show and, behind a second switch, works a room. The app is the MCP server itself, over HTTP at
`http://127.0.0.1:47812/mcp`; nothing is installed beside it. The door itself (listener, token, Settings section, window
list, MCP endpoint) is EMSuiteUI's `ShellAgentDoor` (EMSuiteUI `docs/agent-door.md`), shared with 4DSTEM Studio, whose
door this one follows (4DSTEM Studio `docs/agent-door.md`). This app hands the door its tools.

## Turning it on

1. Settings > Agents > "Let agents on this Mac look at open windows". Off by default.
2. Copy Connection Command, and paste it into Terminal once (Claude Code), or into the Claude desktop extension
   `macEM.mcpb`; Codex takes the address and token in `~/.codex/config.toml` (EMSuiteUI `docs/agent-door.md`).
3. For the tools that act, also "Let agents run analyses". The agent's client asks the person before each such call.

## Tools that look

| Tool | Answer |
|---|---|
| `get_workflow_guide` | how a person works through a file here and how to judge each step (topics `overview`, `eds`, `patterns`, `indexing`, `maps`, `eels`, `image`, `fft`, `diffraction`); read first |
| `list_windows` | the open windows (`w1`, `w2`, ...), each with its shown file, room and number of open files (the door's own tool) |
| `get_window` | the room, the line above its picture (`next_step`: what to do next, what it waits for, or the result; `result_covers`: the whole map or the region its numbers are for; `result_warnings`: each warning in words), the open files (size, calibration, voltage once read), the shown file's number of results, the status line, any error; whether an open runs, the rooms with work in flight, the one-document rooms' files, the app's memory footprint now and at its peak (the size table, #904) |
| `get_image` | the shown image as Export Figure… draws its PNG (display window, colormap, scale bar, marks), longest side up to 1024 px per `scale` step |
| `get_results` | the shown file's finished measurements as Export Results… writes them (CSV) |
| `get_log` | the window's Output lines |
| `list_agent_folder` | the files of the Agent folder the person chose in Settings > Agents, as `open_file` takes them |
| `get_session` | the SEM rows of the Results tray: every SEM result with its group, value, source, time, Info fields, methods and logged lines, and an SEM spectrum's conditions (with the take-off angle) |
| `get_methods_record` | the room on screen's methods record as Export Methods Record… writes it (JSON) and the paragraph Copy Methods Paragraph copies; `leave_out_file_names` names each source "source 1", ... (every room; the first ask in an SEM room or the EDS room may be refused while its file is read for its fingerprint: ask again) |
| `get_eds` | the EDS room: file, picked elements and roles, region, kept regions, line windows' net counts with σ, Auto ID's suggestions, the results table or why the fit failed |
| `get_eds_maps` | the EDS maps as the room's Maps as PNG… draws them |
| `get_patterns` | the Patterns room: scan and pattern size, the file's calibration, the picked position, the map and grid, the colour mix, every processing setting (in `set_pattern_processing`'s names) with each stage's state, why Process is refused, NLPAR's λ, what is running, and the Kikuchi simulation overlay (its mode and settings, what it draws or why it draws nothing) |
| `get_patterns_picture` | `which` map or pattern: the Patterns room's pane as its export draws it (Map PNG…, Pattern PNG…); a small one is enlarged by a whole factor, no smoothing |
| `get_indexing` | the Indexing room: where its patterns come from, the phases, the method and every Hough, Dictionary and Refine setting (in `set_indexing`'s names), the master patterns open, why Index is refused, the run on screen (state, why it failed, patterns no processing stage could take, points indexed per phase, mean confidence or score and fit), the picked point's solution and detected bands, Compare's summary, what is running |
| `get_eels` | the EELS room: the file's spectra, E₀, α, β and their sources, each stage's state, every Processing and Fitting setting (in `set_eels`' names), the picked and offered edges, the edge results with σ and the fit's reduced χ², the regions and their rows, the notices and refusals |
| `get_eels_spectrum` | the selected region's spectrum as Spectrum CSV… writes it, and the regions' rows as Regions CSV… writes them |
| `get_eels_maps` | the EELS maps the Maps control picks, as Maps… draws them |
| `get_maps` | the Maps room: the map and its source (stale when the Indexing room moved on; the Indexing room's run on offer when another map is shown, #1068), phases, points not indexed, the layer and the layers on offer, the picked point's phase, Bunge angles, grain and KAM, Segment's settings and summary, the selected grains, Slip and Texture |
| `get_grains` | after Segment: the grain table (a page of it, by number or largest first) and, with `histogram`, the KAM, GOS or grain size bins as the Histogram tab draws them |
| `get_maps_picture` | `which` map (Export's Map PNG…: the layer with its key or legend, the scale bar, the boundaries when shown) or texture (Texture PNG…) |
| `get_image_room` | the Image room for the shown file: size and calibration, the images of a Velox file of several detectors and those not read, a stack's frame, the measuring tool, the marks (numbered, their points and their values as the Measure section words them), the databar found (its rows, its edge, whether it is left out), an SEM file's rows and vendor fields, the Particles settings, region and raw range, and the last Show Objects' counts, the databar rows left out, sizes and areal density, and for an image the app made (a sum, an edited copy) what it is made of and why the last edit was refused |
| `get_particles` | after Show Objects: the object table (a page, by number or largest first, counted only as the table's switch) or Particles CSV…'s text (Export) |
| `get_profile` | a profile mark's samples as Export Profile… writes them |
| `get_series` | an image series' drift-corrected sum, or the drift behind the sum shown: the settings, the run and why it is off or failed, the sum's line with what to doubt about it, and each frame's drift, match, note and whether it is in the sum (a page), or Export Drift CSV…'s text |
| `get_fft` | the FFT room for the shown file: the region transformed, smoothing and band-pass applied first, the taper (the Window menu), Δq and the Nyquist frequency, the spots (bin, d, \|q\|, angle to the first, neighbour flag, in the mask, or why not measured), the finder's settings, the masked inverse, the HRTEM filters' parameters and last run, the strain maps (GPA: the spots taken as g₁ and g₂, the reference, each map's drawn range (the 99th percentile of its magnitudes; rotation clockwise positive), the validation note), the source pane's view, what is computing |
| `get_fft_data` | `which` radial_profile or spots, as Radial profile CSV… and Spots CSV… write them |
| `get_fft_picture` | `which` transform (Transform PNG…: the spectrum in its Display window, reciprocal scale bar, a ring per measured spot) or source (what the source pane shows) |
| `get_diffraction` | the Diffraction room for the shown pattern: the centre and its source (`finding_centre` true while the beam is still looked for after an open), the scale in use (a ring fit on a standard, the file's axis or a typed Δq) with the wavelength and camera length a fit gives, the beam energy and camera, the standard and its families, the crystal with its lattice and library phase id, k_max and the tolerance, the annulus and tool, the crystal pane's Unit cell switch, a Simulation document's camera length, every ring and spot, and the readout (radius, q, d, family, listed d, deviation, verdict); with `csv`, the Export section's Readout CSV… text |
| `get_spot_table` | Index's answer for the shown pattern: indexing, the verdict and its whole line, the solutions (zone axis, degrees off it, orix quaternion), the score, the fitted scale, the misfit, the spots explained, what to check (a tilt uncertain by more than 1°, a scale off by two, a centre the spots are not symmetric about), zone axis only, scale or spots changed since; the Spots table's rows (spot, hkl, R px, R mm, q, d, d expected, Δd/d %, phase, dynamical intensity; a Simulation document's simulated spots, strongest first) and every spot marked, found or clicked; with `csv`, the Export section's Spots CSV… text (a Simulation document's simulated spots) |
| `get_diffraction_picture` | the pattern shown now as the Diffraction room draws it (its Log switch, colormap, window and gamma; a CBED pattern at the stored thickness shown), with the Ring tool's annulus (dashed white), the fitted rings (yellow, with their d), the marked spots (yellow, numbered as the Spots table) and the simulated spots (cyan, the strongest labelled with hkl) |
| `list_phases` | the phase library on this Mac: each phase's id, name, source and credit, marker, lattice and whether it was edited, its free lattice parameters, unreadable records, and an `add_phase` running or its outcome |
| `read_simulation` | the shown Simulation document or its HRTEM image: phase, zone axis, the zone axis nearest the drawn orientation and the angle off it, the camera length, the Spots table's rows (hkl, R in px and mm, q, d, the dynamical intensity), each spot's Laue zone (`laue_zone`, 0 for the zero-order zone, null where it is not known: more than 5° off the zone axis, and in `get_spot_table` on a measured pattern) and the outer zones' rings (`laue_zone_rings`: order, radius in Å⁻¹ and px, whether it is on the pattern and the sentence that says so), the specimen's summary or refusal (with the strain Build with Strain would accept), the optics, defocus and stored thicknesses, the potential and transfer (point resolution, aperture cut-off, Scherzer defocus), the method line, frozen phonons (σ, configurations, the plan line or why it does not fit, the run's progress, the convergence and where it was read), the atom columns ringed on the image (their count and the first 50 in its pixels with their elements), Place Beside and its readout, whether a run is going or the waves are stale, and the sections' failure sentences |
| `read_dynamical` | the Simulation section's Intensities: Kinematic or Dynamical, the stored thicknesses and the one shown, the method line, why the kinematical spots are drawn instead, the beams with their intensity, and Index's spot rows with theirs and their phase, which names an outer Laue zone |
| `read_cbed` | the Beam and CBED rows: the settings, the semiangle used and the largest that keeps the discs apart, the overlap sentence, the plan and small-box warning, the beam tilt the run takes from the orientation drawn by hand (`tilt_mrad` along rows and columns, `tilt_degrees`), why Show CBED Pattern cannot run, the run's progress and failure, the stored patterns, the depth chip and the method line |
| `read_thickness` | the Thickness section for the pattern shown: the verdict and sentence, the thickness, extinction distances and residual, the fringe line, the method line, the profile with the fitted curve and the minima, and whether Use in Simulation is offered |
| `read_stem` | the STEM section: the settings with the defocus and step used, the plan line, the wrap and band warnings, why Simulate cannot run, the run's progress and positions (`extent`: "40 of 63 positions"), whether the settings changed since, the detector band, the scattered intensity against angle, the "not quantitative" chip and the method line |
| `read_atom_model` | the Specimen section's source (Phase or Atom Model), a file being read or why the last one was not opened, and with a model its file, atoms by element, the beam axis, its own thickness along the beam, the box, the summary and the notes |
| `get_abtem_script` | the Python script Export abTEM Script… writes for the HRTEM image (name and text), once the exit waves are current |
| `get_indexing_picture` | `which` map (the layer as Export's Map PNG… draws it), pattern (as indexed, without the band overlay) or best_match (a Dictionary run's) |
| `get_crystal_view` | the Diffraction room's crystal pane: shown or hidden, the phase, the zone axis nearest the drawn orientation and the tilt off it, the orientation as the 3 by 3 matrix the simulated spots are drawn with, the unit cell switch and the scene (atoms and bonds by element, cell lengths); with `picture`, the pane's picture (the first ask starts the drawing and answers 409, ask again); empty, said in words, while the spots are off or a Simulation document has no phase yet |

Every picture and number comes from the code that draws or exports it for the person, so the agent judges what the
person sees. Numbers in JSON fields use a point, and so do the sentences written for the answer. A text the window keeps is handed
on as it stands: the status and Output lines, a room's notices and the refusal of a run. It was written in the Mac's Region
unless an agent's own call wrote it, so read numbers from the fields, never from these texts.

## Tools that act

Behind "Let agents run analyses". Each goes through the entry point its control uses and leaves an Output line that starts
"An agent", so the person can tell the agent's steps from their own.

| Tool | Does |
|---|---|
| `select_room` | moves the window to a room, as the room bar does; a room the files do not fill is refused with the room bar's reason |
| `set_diffraction_part` | shows a part of the Diffraction workspace (calibrate, index, crystal, simulate, tiltPlan, powder, thickness), as its step in the sidebar does or, for tiltPlan and powder, the Beside the Pattern control inside Index and Simulate; a part the document has nothing for is refused with its reason; get_window's `diffraction_part` says the part shown |
| `set_imaging_step` | shows a step of the Imaging workspace (simulate, measure, particles, fft), as its row in the sidebar does; simulate is a simulated image's alone; get_window's `imaging_step` says the step shown |
| `set_simulation_step` | shows a step of the simulation the window's file belongs to (crystal, diffraction, hrtem, cbed, stem), as its row in the sidebar's Simulation section does; hrtem, cbed and stem are tabs of their own, brought forward or opened, and opening cbed or stem runs nothing; refused with the reason while there is no phase |
| `open_demo` | opens a demo document in its room, as Help > Open Demo Data does |
| `open_file` | opens a file of the Agent folder (Settings > Agents) as File > Open does, in the room that fits it; paths outside the folder are refused; `room` (eds or eels) answers the question File > Open asks for TIA spectra no `.emi` places, and such spectra are refused without it; the work done on the file earlier comes back with it (`get_window` says `restoring_work` until it is there), and `fresh` opens it as new, leaving that work alone (refused for a file that is open already) |
| `set_eds` | picks and removes elements, sets an element's role (quantify or fit only), chooses the region (whole, rectangle, ellipse, polygon, a kept region), keeps the selected region as Pin Region does, draws a line profile as the Line tool does, and sets the fit: `continuum` (polynomial, exSpy's and the default, or al_k_edge), beam energy, absorption, thickness, estimator, axis lock and the fit's upper end; `get_eds` states them under `method` |
| `run_eds` | Auto ID, Quantify or Stop; answers at once, `get_eds` says busy until done |
| `run_room` | presses the shown room's toolbar verb, as ⌘R does (Quantify, Run, Process, Index, Segment, Simulate; in Diffraction the part's own: Calibrate, Index, Simulate for a CBED pattern, Measure in Thickness, none in Tilt Plan and Powder or for a Simulation document); refused with the button's own words while it cannot run |
| `stop_run` | Stop, as ⌘. does: the shown room's run or open, or a run left going in another room |
| `select_scan_position` | picks a scan position (x column, y row) as a click on the Patterns, Indexing or Maps room's map does; in the Indexing room the pattern pane shows it as indexed, in the Maps room the grain under it is selected |
| `set_patterns` | the Virtual images section (grid, map, tile, colour mix, tiles pane), the pattern's Raw/Processed switch and the Simulation section (overlay, Min d, Band width, Zone axes, Labels, Blend); says when a new grid also dropped the tile map or the mix |
| `set_pattern_processing` | the Processing sections' settings (static and dynamic background, intensity, FFT filter, binning, neighbour averaging, NLPAR), only those given |
| `set_indexing` | the Indexing room's Display (layer, detected bands, simulation, Compare A and B), Method, Hough, Dictionary and Refine settings, only those given; `reset` goes back to a section's defaults first |
| `set_indexing_phase` | adds a built-in phase; turns a phase on or off, sets its reflector list or its master pattern, or removes it |
| `open_in_maps` | Open in Maps: the run on screen goes to the Maps room |
| `set_maps` | the Maps room's source, layer, Segment settings (boundary angle, minimum size, KAM maximum), boundaries, load axis and slip systems, texture phase, the Detail panel's tab (point, pole figures, ODF, histogram) and the histogram's kind |
| `set_eels` | the EELS room's Processing (alignment, threshold, deconvolution, mean free path; `align` runs Align alone), Fitting (model, fit end, background, convolution, E₀, α, β) and Maps (segment, display filter) settings |
| `set_eels_edges` | the periodic table: adds an element's default edge, removes an element, picks single edges, fit only or quantify, resets the windows, MLLS references |
| `set_eels_region` | the EELS region: whole map, a rectangle or ellipse, a kept region by name, or removes one |
| `set_image_room` | the measuring tool beside the picture, the image shown of a file of several, a stack's frame, step and Same contrast for every frame, and the Calibration section's Set Scale (a line's pixels and its known length) and Use the File's Calibration and its Databar switch |
| `set_series` | an image series' Series and Alignment sections (sum or mean, shared or whole area, frames left out, what a frame is compared with, second pass, smoothing, parts of a pixel), Align and Sum, Stop, and Show Sum; the sum opens in a tab of its own |
| `edit_image` | the Edit section: crop, quarter turns, flips, a turn by an angle, bin and smooth, and Undo, Redo and Revert; a file's first edit opens a copy in a tab of its own |
| `set_marks` | adds a distance, angle or profile mark from points in image pixels as a drag does, selects a mark, removes marks, sets the selected profile's width |
| `set_particles` | the Particles section's settings (bright or dark, manual level or Otsu, smoothing, connectivity, minimum area, Split touching particles with its centre distance, Leave out edge particles, region, mask tint), Show Objects, Hide, and the object selected |
| `set_fft` | the FFT room's Region (a square, centred, whole), taper (the Window menu), smoothing and band-pass, the source pane's view, the mask's radius and edge, the spot finder's settings, the HRTEM filters' parameters, and Filter, the strain reference and Map Strain |
| `set_fft_spots` | Find Spots, Measure at… (whole bins from the centre), selects and removes spots, puts spots in or out of the mask |
| `set_diffraction` | the Diffraction room's Centre (typed, or a fitted ring's), Calibration (standard, ring, Calibrate on Ring, Clear, typed Δq and kV for a file without them, camera and pixel pitch), Phases (a standard as the crystal, k_max, tolerance; a library phase through `add_phase`), the annulus, Fit Ring (it and Calibrate on Ring refused on a computed pattern, which has no ring to fit), the tool, the log display and the Crystal View's Unit cell switch (refused, as the switch is off, while the pane is hidden) |
| `save_diffraction` | writes Export's Spots CSV (a Simulation document's simulated spots), Readout CSV, or the pattern's PNG with its marked and simulated spots into the Agent folder; refused while the item is off |
| `set_diffraction_marks` | adds a spot as a click on the pattern does, selects a ring or spot, removes one or all |
| `new_simulation` | File > New Simulation: a simulated pattern with no measured one, in the Diffraction room with the simulated spots on and the Add Phase sheet in front (add_phase takes it down); a window that holds a file gives it a tab of its own |
| `index_pattern` | presses Index (optionally Remove Spots first, and Fit scale on or off) and answers at once with `get_spot_table`'s answer; refused in the room's words without a centre, a scale, a beam energy or a crystal |
| `set_zone_axis` | the Index section's zone axis (as typed) and turn, its Solution stepper and Flip 180°, and the Tilt tool's tilt and ⌥ turn; answers with the orientation's place once set by hand |
| `simulate_pattern` | the Simulation section's overlay, labels and their mode (`label_mode`: strongest, all or off), double diffraction and excitation error; answers with the simulated spots on the pattern (each with its Laue zone and whether it lies off the Ewald sphere, and flagged when double diffraction adds it) or why there are none, and the radius of each outer Laue zone's ring |
| `add_phase` | adds a Materials Project entry by its id to the library as Add Phase… does (the open service, or the person's own key from Settings; no tool takes or shows a key), and with `show` shows it in the Diffraction room; answers at once, `list_phases` says when it is in |
| `set_phase_lattice` | sets a library phase's free lattice parameters (DiffractoKit's `editingLattice`: tied ones follow, a change of Laue class is refused); the Diffraction room takes the edit when it shows the phase |
| `set_simulation` | the Simulation document's settings through its sections' controls: the library phase and zone axis, thickness and Build with Strain, defocus or Scherzer and the thickness shown, voltage and camera length (the Diffraction room's Microscope section), optics preset, Cs, spreads, aperture, field of view, the atom columns ringed on the image, frozen phonons with σ and configurations, Place Beside (the measured image, layout, rotation, inset size) |
| `run_simulation` | Show HRTEM Image and its run: the static lattice's exit waves, or Simulate and Continue with frozen phonons; `stop_run` stops it and keeps the configurations done |
| `set_relationship` | the Precipitate section: the precipitate (a library phase, a standard, an open crystal, or none; nothing is set by default; no built-in example), its two parallel pairs, which variants are shown, the overlay, double diffraction with the matrix; answers the variants, their groups and the sentences |
| `powder_pattern` | the Powder section (rings or X-ray, the line, the range or reach, a phase to compare with, overlap marks); writes the peak table CSV or the .xy profile into the Agent folder |
| `find_phases` | the Find Phases sheet: the elements (typed or `elements_from_eds`), Search Materials Project (keyless; answers at once, `materials_project.state` searching until it lands) and its Stop, Fit scale, Rank (answers at once, `running` until it lands) and Use Phase; answers the ranked rows with their source, their sentences and the ties, how many candidates came from My Phases and from the Materials Project, and the search's limits |
| `plan_tilt` | the Holder section: the tilts now, the limits, the tilt axis typed, forgotten or calibrated from another open pattern, the β sense (found by the calibration or set by hand; a pair that changes one tilt only is refused as ambiguous), a zone axis picked on the map; writes the Tilt List CSV into the Agent folder |
| `set_dynamical` | the Simulation section's Intensities: Kinematic or Dynamical (Dynamical runs the multislice, as the section does) and the stored thickness shown; Dynamical is refused with the section's sentence while an atom model is the source |
| `set_cbed` | the Simulation section's Beam (Parallel or Convergent) and CBED settings: semiangle or Fit Discs, largest thickness, angular step, pattern edge, and the stored pattern shown; with an atom model as the source Fit Discs is refused and `read_cbed` gives the overlay's refusal |
| `run_cbed` | Show CBED Pattern: opens the pattern in the Diffraction room and runs its toolbar Simulate, at the beam tilt drawn by hand (`set_zone_axis` `tilt_down`, `tilt_across`; at most 50 mrad); refused with the section's words while it cannot run |
| `stop_cbed` | the CBED pattern's toolbar Stop; the patterns stored stay |
| `measure_thickness` | Measure Thickness on the pattern shown: the two-beam fit across the diffracted disc (Kelly et al. 1975), on a measured pattern or a simulated CBED pattern run at a hand tilt to one strong reflection; `read_thickness` gives the verdict |
| `use_measured_thickness` | Use in Simulation: the thickness found becomes the Simulation document's specimen thickness; refused while the document simulates an atom model (its thickness is the model's own) |
| `set_stem` | the STEM section: semiangle, defocus or Scherzer, scan step or Nyquist, Collect to, and the detector (a preset, or Custom with inner and outer angles on whole rings) |
| `run_stem` | Show STEM Image, which runs the image's toolbar Simulate or Continue as the section's button does; the image fills as it is computed, coarse first; refused with the section's words while it cannot run |
| `stop_stem` | the STEM image's toolbar Stop: the run ends after the round of positions under way, at most about two seconds later, the positions done stay and `run_stem` continues at once, or builds the potential again when it is no longer in memory (the round took longer than that, another simulation ran, a setting changed); a position not yet reached shows its nearest neighbour's value, as the image's notes say |
| `set_atom_model` | the Specimen section's Source: an atom model file of the Agent folder (CIF, XYZ or POSCAR) read as Atom Model… does, back to the phase, and Beam along (c, a or b); answers at once, `read_atom_model` says when the file is in or why it was refused |
| `select_grains` | selects grains as the grain table does, or none |

The EDS tools are EMSuiteUI's `EDXAgentTools`, written once and registered by both apps.

## Coverage

`EMStudio/App/AgentDoorCoverage.swift` lists every control in the app, by its accessibility identifier, with how an agent
reaches it: the tool that does it, already seen in a get tool's answer, left to the person on purpose (with the reason), or a
gap with its open issue. `AgentDoorCoverageTests` fails when a control has no row, a row names a tool the door does not have,
or a row outlives its control, so a new control cannot ship undecided. The menu bar has its own table beside it, `menuItems`: every item of the File, View, Image, Workspace and Help menus by its title as the source writes it, held by the same test. Every tool that acts is in the table above, and the test fails when one is not. A feature that adds a room action adds its row in the same PR, and the release walk reads the gaps. The release walk reads the gaps left in the table, each with its open issue. A room's open panel is the
person's; `open_file` opens a file of the Agent folder and `open_demo` the shipped demos. The EDS room's own controls are
EMSuiteUI's and are reached through its tools. The bottom area's tabs (Output and the room's tables, one at a time at full width,
chosen in the area's header, #1112) and its one toggle are the person's layout, as the sidebar and the inspector are: no tool picks
a tab, and none needs to, because `get_diffraction` (the readout), `get_spot_table` (the spots), `powder_pattern` (the peaks),
`get_grains` (the grains) and `get_maps` (the slip planes) answer every table's rows whichever tab is shown.

## Code

`EMStudio/App/`: `AgentDoorTools.swift` (the door and the tools that look), `AgentDoorRooms.swift` (the tools that act),
`AgentDoorPatterns.swift` (the toolbar verb and the Patterns room), `AgentDoorIndexing.swift` (the Indexing room), `AgentDoorMaps.swift` (the Maps room), `AgentDoorEELS.swift` (the EELS room), `AgentDoorImage.swift` (the Image room), `AgentDoorFFT.swift` (the FFT room), `AgentDoorDiffraction.swift` (the Diffraction room), `AgentDoorIndex.swift` (Index, the Spots table and the simulated spots), `AgentDoorPhases.swift` (the phase library), `AgentDoorSession.swift` (the SEM session),
`AgentDoorGuide.swift` (the workflow guide) and `AgentDoorCoverage.swift`. Settings > Agents is `AgentSettingsView` on
EMSuiteUI's `AgentDoorSettingsSection`.
