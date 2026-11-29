// setlist-demucs: splits a song into stems with demucs.cpp (htdemucs / htdemucs_ft), no audio-format
// code of its own. Input and outputs are raw interleaved stereo float32 at 44100 Hz, which ffmpeg
// makes and reads (-f f32le -ac 2 -ar 44100).
//
//   setlist-demucs <models dir> <in.f32> <out dir> <threads> <ft|fast> <stems: comma list of
//                  drums,bass,other,vocals>
//
// Prints "PROGRESS <stem> <0-100>" lines and "DONE <stem> <path>" lines on stdout.
#include "model.hpp"
#include "tensor.hpp"
#include "threaded_inference.hpp"
#include <Eigen/Dense>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <map>
#include <sstream>
#include <string>
#include <vector>

using namespace demucscpp;

static Eigen::MatrixXf read_f32(const std::string &path)
{
    std::ifstream in(path, std::ios::binary);
    if (!in) { std::cerr << "cannot read " << path << std::endl; exit(2); }
    std::vector<char> data((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    size_t bytes = data.size();
    const float *f = reinterpret_cast<const float *>(data.data());
    size_t n = bytes / sizeof(float) / 2;
    Eigen::MatrixXf ret(2, n);
    for (size_t i = 0; i < n; ++i) { ret(0, i) = f[2 * i]; ret(1, i) = f[2 * i + 1]; }
    return ret;
}

static void write_f32(const Eigen::Tensor3dXf &out, int target, long cols, const std::string &path)
{
    std::ofstream o(path, std::ios::binary);
    std::vector<float> buf(2 * cols);
    for (long i = 0; i < cols; ++i) { buf[2 * i] = out(target, 0, i); buf[2 * i + 1] = out(target, 1, i); }
    o.write(reinterpret_cast<const char *>(buf.data()), buf.size() * sizeof(float));
}

int main(int argc, const char **argv)
{
    if (argc != 7)
    {
        std::cerr << "usage: setlist-demucs <models dir> <in.f32> <out dir> <threads> <ft|fast> <stems>" << std::endl;
        return 1;
    }
    std::string model_dir = argv[1], in_file = argv[2], out_dir = argv[3];
    int threads = std::stoi(argv[4]);
    bool ft = std::string(argv[5]) == "ft";
    std::vector<std::string> wanted;
    { std::stringstream ss(argv[6]); std::string s; while (std::getline(ss, s, ',')) wanted.push_back(s); }
    const std::map<std::string, int> index = {{"drums", 0}, {"bass", 1}, {"other", 2}, {"vocals", 3}};

    Eigen::MatrixXf audio = read_f32(in_file);
    std::filesystem::create_directories(out_dir);
    std::cout << std::fixed;

    auto model_path = [&](const std::string &stem) {
        std::string needle = ft ? "htdemucs_ft_" + stem : "htdemucs-4s";
        for (const auto &e : std::filesystem::directory_iterator(model_dir))
            if (e.path().string().find(needle) != std::string::npos) return e.path().string();
        std::cerr << "no model for " << needle << " in " << model_dir << std::endl; exit(3);
    };

    // The plain model gives every stem in one pass; the fine-tuned set runs one model per stem.
    demucs_model shared;
    bool shared_loaded = false;
    Eigen::Tensor3dXf shared_out;
    for (const auto &stem : wanted)
    {
        auto it = index.find(stem);
        if (it == index.end()) { std::cerr << "unknown stem " << stem << std::endl; return 4; }
        Eigen::Tensor3dXf out;
        if (ft)
        {
            demucs_model m;
            if (!load_demucs_model(model_path(stem), &m)) { std::cerr << "cannot load model" << std::endl; return 5; }
            out = demucscppthreaded::threaded_inference(m, audio, threads, "PROGRESS " + stem + " ");
        }
        else
        {
            if (!shared_loaded)
            {
                if (!load_demucs_model(model_path(stem), &shared)) { std::cerr << "cannot load model" << std::endl; return 5; }
                shared_out = demucscppthreaded::threaded_inference(shared, audio, threads, "PROGRESS all ");
                shared_loaded = true;
            }
            out = shared_out;
        }
        std::string path = out_dir + "/" + stem + ".f32";
        write_f32(out, it->second, audio.cols(), path);
        std::cout << "DONE " << stem << " " << path << std::endl;
    }
    return 0;
}
