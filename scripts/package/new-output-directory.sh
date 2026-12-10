# Create missing parents and reject an existing output directory or file.
openfood_new_output_directory() {
    mkdir -p -- "$(dirname -- "$1")" && mkdir -- "$1"
}
