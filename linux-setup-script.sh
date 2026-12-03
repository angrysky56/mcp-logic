#!/bin/bash

# Color codes for pretty output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m' # No Color

# Print colorized message
function print_message() {
	echo -e "${GREEN}[MCP-LOGIC SETUP]${NC} $1"
}

function print_warning() {
	echo -e "${YELLOW}[WARNING]${NC} $1"
}

function print_error() {
	echo -e "${RED}[ERROR]${NC} $1"
}

# Detect the platform so install hints match the user's package manager
OS_NAME="$(uname -s)"

# Print the install command for a package on this platform
function install_hint() {
	local brew_pkg="$1"
	local apt_pkg="$2"
	if [[ ${OS_NAME} == "Darwin" ]]; then
		echo "brew install ${brew_pkg}"
	else
		echo "sudo apt-get install ${apt_pkg}"
	fi
}

# Check if dependencies are installed
function check_dependencies() {
	print_message "Checking dependencies..."
	local missing=0
	local hint

	# Check for git
	if ! command -v git &>/dev/null; then
		hint="$(install_hint git git)"
		print_error "Git is not installed. Please install it with: ${hint}"
		missing=1
	fi

	# Check for cmake
	if ! command -v cmake &>/dev/null; then
		hint="$(install_hint cmake cmake)"
		print_error "CMake is not installed. Please install it with: ${hint}"
		missing=1
	fi

	# Check for a C compiler (LADR is written in C)
	if ! command -v cc &>/dev/null && ! command -v gcc &>/dev/null; then
		if [[ ${OS_NAME} == "Darwin" ]]; then
			print_error "No C compiler found. Please install the Xcode Command Line Tools with: xcode-select --install"
		else
			print_error "Build tools are not installed. Please install them with: sudo apt-get install build-essential"
		fi
		missing=1
	fi

	# Check for uv (manages the Python environment)
	if ! command -v uv &>/dev/null; then
		if [[ ${OS_NAME} == "Darwin" ]]; then
			print_error "uv is not installed. Please install it with: brew install uv"
		else
			print_error "uv is not installed. Please install it with: curl -LsSf https://astral.sh/uv/install.sh | sh"
		fi
		missing=1
	fi

	if [[ ${missing} -ne 0 ]]; then
		print_error "Install the missing dependencies above, then run this script again."
		exit 1
	fi

	# Docker is only needed for the optional container workflow
	if ! command -v docker &>/dev/null; then
		print_warning "Docker is not installed. It is only needed for ./run-mcp-logic.sh; local use works without it."
	fi

	print_message "All dependencies are installed."
}

# Clone and build LADR (Prover9)
function setup_ladr() {
	print_message "Setting up LADR (Prover9)..."

	# Get the current directory (MCP-Logic project root)
	MCP_LOGIC_ROOT="$(pwd)"

	# Check if LADR directory already exists
	if [[ -d "${MCP_LOGIC_ROOT}/ladr" ]]; then
		print_warning "LADR directory already exists at ${MCP_LOGIC_ROOT}/ladr"
		read -p "Do you want to remove it and clone again? (y/n) " -n 1 -r
		echo
		if [[ ${REPLY} =~ ^[Yy]$ ]]; then
			rm -rf "${MCP_LOGIC_ROOT}/ladr"
		elif [[ -x "${MCP_LOGIC_ROOT}/ladr/bin/prover9" && -x "${MCP_LOGIC_ROOT}/ladr/bin/mace4" ]]; then
			print_message "Using existing LADR build."
			return
		else
			print_message "Existing LADR directory has no built binaries; building it now."
		fi
	fi

	# Clone the LADR repository
	if [[ ! -d "${MCP_LOGIC_ROOT}/ladr" ]]; then
		print_message "Cloning LADR repository..."
		if ! git clone https://github.com/laitep/ladr.git "${MCP_LOGIC_ROOT}/ladr"; then
			print_error "Failed to clone the LADR repository."
			exit 1
		fi
	fi

	# Build LADR
	print_message "Building LADR..."
	cd "${MCP_LOGIC_ROOT}/ladr" || exit

	# LADR is pre-C99 code. Recent compilers (Apple clang, GCC 14+) reject
	# implicit int and implicit function declarations as errors, so build it
	# in gnu89 mode and keep the remaining legacy diagnostics as warnings.
	# Scope CFLAGS to a subshell so they do not leak into setup_venv().
	(
		export CFLAGS="${CFLAGS-} -std=gnu89 -Wno-implicit-int -Wno-implicit-function-declaration -Wno-int-conversion -Wno-incompatible-pointer-types"

		# Check if run_cmake.sh exists
		if [[ -f "./run_cmake.sh" ]]; then
			chmod +x ./run_cmake.sh
			./run_cmake.sh
		else
			# Manual build if script doesn't exist
			mkdir -p build
			cd build || exit
			cmake ..
			make
			make install
		fi
	)

	# Check if prover9 was successfully built
	if [[ -x "${MCP_LOGIC_ROOT}/ladr/bin/prover9" && -x "${MCP_LOGIC_ROOT}/ladr/bin/mace4" ]]; then
		print_message "LADR (Prover9 and Mace4) built successfully!"

		# Create a symlink for Windows compatibility if it doesn't exist
		if [[ ! -f "${MCP_LOGIC_ROOT}/ladr/bin/prover9.exe" ]]; then
			ln -s "${MCP_LOGIC_ROOT}/ladr/bin/prover9" "${MCP_LOGIC_ROOT}/ladr/bin/prover9.exe"
			print_message "Created prover9.exe symlink for Windows compatibility"
		fi
	else
		print_error "Failed to build LADR (Prover9). Please check the build logs."
		exit 1
	fi

	# Return to the MCP-Logic root directory
	cd "${MCP_LOGIC_ROOT}" || exit
}

# Setup virtual environment
function setup_venv() {
	print_message "Setting up Python virtual environment..."

	# Get the current directory (MCP-Logic project root)
	MCP_LOGIC_ROOT="$(pwd)"

	# Check if virtual environment already exists
	if [[ -d "${MCP_LOGIC_ROOT}/.venv" ]]; then
		print_warning "Virtual environment already exists at ${MCP_LOGIC_ROOT}/.venv"
		read -p "Do you want to remove it and create a new one? (y/n) " -n 1 -r
		echo
		if [[ ${REPLY} =~ ^[Yy]$ ]]; then
			rm -rf "${MCP_LOGIC_ROOT}/.venv"
		else
			print_message "Using existing virtual environment."
			return
		fi
	fi

	# Create the virtual environment and install the locked dependencies
	print_message "Installing Python dependencies with uv..."
	cd "${MCP_LOGIC_ROOT}" || exit
	if ! uv sync; then
		print_error "uv sync failed. Please check the output above."
		exit 1
	fi

	if ! uv run python -c "import mcp_logic.server" &>/dev/null; then
		print_error "The mcp_logic package could not be imported after installation."
		exit 1
	fi

	print_message "Virtual environment setup complete."
}

# Create run scripts and the Claude Desktop config
function create_docker_files() {
	print_message "Creating run scripts and Claude Desktop config..."

	# Get the current directory (MCP-Logic project root)
	MCP_LOGIC_ROOT="$(pwd)"
	LADR_BIN_PATH="${MCP_LOGIC_ROOT}/ladr/bin"
	# Claude Desktop does not inherit the shell PATH, so use uv's absolute path
	UV_PATH="$(command -v uv)"

	# The Dockerfile is maintained in the repository; do not regenerate it.

	# Create Linux run script
	cat >"${MCP_LOGIC_ROOT}/run-mcp-logic.sh" <<EOF
#!/bin/bash

# Port selection - try several ports in case some are in use
PORTS=(8888 8889 8890 8891 8892)
PORT=0

# Find an available port
for test_port in "\${PORTS[@]}"; do
    if ! ss -tulpn | grep -q ":\$test_port "; then
        PORT=\$test_port
        break
    fi
done

if [ \$PORT -eq 0 ]; then
    echo "Error: All ports are in use. Please free up one of these ports: \${PORTS[*]}"
    exit 1
fi

# Path to local Prover9 installation
PROVER9_PATH="${LADR_BIN_PATH}"

# Show info
echo "Using port \$PORT"
echo "Using Prover9 from \$PROVER9_PATH"

# Build the Docker image
echo "Building Docker image..."
docker build -t mcp-logic .

if [ \$? -eq 0 ]; then
  echo "Build successful! Running container on port \$PORT..."
  
  # Kill any existing container with the same name
  docker kill mcp-logic 2>/dev/null || true
  docker rm mcp-logic 2>/dev/null || true
  
  # Run the container with the local Prover9 binaries mounted
  docker run -it --rm \\
    -p \$PORT:8888 \\
    -v "\$(pwd)/src:/app/src" \\
    -v "\$PROVER9_PATH:/usr/local/prover9-mount" \\
    --name mcp-logic \\
    mcp-logic
else
  echo "Build failed. Check the logs above for details."
fi
EOF

	# Create Windows run script
	cat >"${MCP_LOGIC_ROOT}/run-mcp-logic.bat" <<EOF
@echo off
setlocal EnableDelayedExpansion

:: Port selection - try several ports
set PORTS=8888 8889 8890 8891 8892
set PORT=0

:: Find an available port (Windows doesn't have an easy way to check ports)
:: We'll just use 8888 for simplicity, the Docker service will tell us if it's in use
set PORT=8888

:: Path to local Prover9 installation - convert to Windows path format
set PROVER9_PATH=%CD%\\ladr\\bin

:: Show info
echo Using port %PORT%
echo Using Prover9 from %PROVER9_PATH%

:: Build the Docker image
echo Building Docker image...
docker build -t mcp-logic .

if %ERRORLEVEL% EQU 0 (
  echo Build successful! Running container on port %PORT%...
  
  :: Kill any existing container with the same name
  docker kill mcp-logic 2>nul
  docker rm mcp-logic 2>nul
  
  :: Run the container with the local Prover9 binaries mounted
  :: Convert Windows paths to Docker paths
  set DOCKER_SRC=%CD%\\src
  set DOCKER_SRC=!DOCKER_SRC:\\=/!
  
  set DOCKER_PROVER9=%PROVER9_PATH%
  set DOCKER_PROVER9=!DOCKER_PROVER9:\\=/!
  
  docker run -it --rm ^
    -p %PORT%:8888 ^
    -v !DOCKER_SRC!:/app/src ^
    -v !DOCKER_PROVER9!:/usr/local/prover9-mount ^
    --name mcp-logic ^
    mcp-logic
) else (
  echo Build failed. Check the logs above for details.
)
EOF

	# Create local run script (non-Docker)
	cat >"${MCP_LOGIC_ROOT}/run-mcp-logic-local.sh" <<EOF
#!/bin/bash

# Port selection - try several ports in case some are in use
PORTS=(8888 8889 8890 8891 8892)
PORT=0

# Find an available port
for test_port in "\${PORTS[@]}"; do
    if ! ss -tulpn | grep -q ":\$test_port "; then
        PORT=\$test_port
        break
    fi
done

if [ \$PORT -eq 0 ]; then
    echo "Error: All ports are in use. Please free up one of these ports: \${PORTS[*]}"
    exit 1
fi

# Project and Prover9 paths
PROJECT_PATH="${MCP_LOGIC_ROOT}"
PROVER9_PATH="\$PROJECT_PATH/ladr/bin"

# Show info
echo "Using port \$PORT"
echo "Using Prover9 from \$PROVER9_PATH"

# Create and activate virtual environment if it doesn't exist
if [ ! -d "\$PROJECT_PATH/.venv" ]; then
    echo "Creating virtual environment..."
    cd "\$PROJECT_PATH"
    pip install uv
    uv venv
    source "\$PROJECT_PATH/.venv/bin/activate"
    uv pip install -e .
else
    source "\$PROJECT_PATH/.venv/bin/activate"
fi

# Run the server
echo "Starting MCP-Logic server..."
cd "\$PROJECT_PATH"
uv --directory "\$PROJECT_PATH" run python -m mcp_logic --prover-path "\$PROVER9_PATH"
EOF

	# Create Claude app config for direct non-Docker use
	cat >"${MCP_LOGIC_ROOT}/claude-app-config.json" <<EOF
{
  "mcpServers": {
    "mcp-logic": {
      "command": "${UV_PATH}",
      "args": [
        "--directory", 
        "${MCP_LOGIC_ROOT}",
        "run", 
        "python",
        "-m",
        "mcp_logic",
        "--prover-path", 
        "${MCP_LOGIC_ROOT}/ladr/bin"
      ]
    }
  }
}
EOF

	# Make the run scripts executable
	chmod +x "${MCP_LOGIC_ROOT}/run-mcp-logic.sh"
	chmod +x "${MCP_LOGIC_ROOT}/run-mcp-logic-local.sh"

	print_message "Configuration files created successfully!"
}

# Main setup function
function setup() {
	print_message "Starting MCP-Logic setup..."

	# Check dependencies
	check_dependencies

	# Setup LADR (Prover9)
	setup_ladr

	# Setup virtual environment
	setup_venv

	# Create Docker files
	create_docker_files

	print_message "Setup completed successfully!"
	print_message "To run the MCP-Logic server with Docker, use: ./run-mcp-logic.sh"
	print_message "For Claude Desktop integration, use the configuration in claude-app-config.json"
}

# Run the setup
setup
