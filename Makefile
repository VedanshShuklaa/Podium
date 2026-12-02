# Podium — every published number comes from one of these commands (spec §9).
DATASET ?= mainnet-ethusdc500-26198000-26414000
RUN ?= full
PY ?= python3

.PHONY: fetch crosscheck validate derive test test-pipeline replay report reference evidence study study-fetch check-local demo-local sizes

fetch:            ## network: pull logs and headers, validate, pin
	$(PY) -m pipeline.fetch --dataset $(DATASET)

crosscheck:       ## network: re-pull swaps from a second operator and compare
	$(PY) -m pipeline.crosscheck --dataset $(DATASET)

validate:         ## offline checks on the committed tape
	$(PY) -m pipeline.validate --dataset $(DATASET)

derive:           ## LP statistics, periods, packed tape, fee-growth fixture
	$(PY) -m pipeline.derive --dataset $(DATASET)

test-pipeline:
	$(PY) -m unittest discover -s pipeline/tests -t .

test: test-pipeline
	forge test

sizes:
	forge build --sizes --skip test --skip script

# Run ids and row ranges (spec §10.6): dev 0-29703, holdout 29704-47255, full 0-47255.
replay:
	@case "$(RUN)" in \
	  dev) FROM=0; TO=29703;; holdout) FROM=29704; TO=47255;; *) FROM=0; TO=47255;; esac; \
	  FOUNDRY_PROFILE=replay DATASET=$(DATASET) RUN_ID=$(RUN) ROW_FROM=$${FROM} ROW_TO=$${TO} \
	  forge test --match-contract ReplayFull -vv

reference:
	$(PY) -m sim.reference --dataset $(DATASET) --run $(RUN)

report:
	$(PY) -m pipeline.report --dataset $(DATASET) --run $(RUN)

evidence: derive test
	$(MAKE) replay RUN=dev && $(MAKE) replay RUN=holdout && $(MAKE) replay RUN=full
	$(MAKE) reference RUN=full && $(MAKE) report RUN=full

study-fetch:      ## network: pull every 30-day window since 2025 and compare it with a second operator (about an hour)
	$(PY) -m pipeline.study fetch && $(PY) -m pipeline.study crosscheck

study:            ## replay every window, the long run and the tables (docs/study.md)
	$(PY) -m pipeline.study run && $(PY) -m pipeline.study long && $(PY) -m pipeline.study follow && $(PY) -m pipeline.study table

check-local:
	$(PY) scripts/check-local.py

demo-local:
	$(PY) scripts/demo-local.py
