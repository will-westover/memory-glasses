help:
	@grep -E "^[a-z-]+:.*## " Makefile | sed -E "s/:.*## /	/" | expand -t 12

test: ## Run the server tests
	cd server && uv run pytest -q

evals: ## Ask the dev questions and grade the agent's answers
	cd server && uv run python -m server.evals $(ARGS)

recall: ## Check whether the first search finds each question's evidence
	cd server && uv run python -m server.evals --search --set all $(ARGS)

recordings: ## List the recordings
	cd server && uv run python -m server.db list

deploy: ## Build the server and deploy it to Cloud Run
	R2_ACCOUNT_ID=$$(grep "^R2_ACCOUNT_ID=" server/.env | cut -d= -f2) server/deploy/deploy.sh

app: ## Build the iPhone app for the Simulator
	cd app && xcodebuild -scheme MemoryGlasses -configuration Debug -destination "generic/platform=iOS Simulator" build | grep -E "error|BUILD"

protocol: ## Test the Bluetooth protocol and check the app against it
	firmware/protocol/check.sh

firmware: ## Build the glasses firmware
	cd firmware/glasses && cargo build --release --bin glasses

flash: ## Build the firmware and flash it over USB
	firmware/glasses/flash.sh

publish: ## Publish the firmware so the glasses update themselves
	firmware/glasses/publish.sh

.PHONY: help test evals recall recordings deploy app protocol firmware flash publish
