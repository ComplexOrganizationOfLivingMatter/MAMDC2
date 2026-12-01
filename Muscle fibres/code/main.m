%% Pipeline for myotubes culture analysis
% This script performs post-processing on semantic segmentation masks,
% extracts skeletonized myofibres, and analyzes nuclei distribution.

clear all;
close all;
addpath(genpath('lib')) % Load custom utility functions

%% 1. Path Configuration
% Define source directories for inferred masks, raw images, and output results
inferredImagesPath = fullfile('..','biapyModel','myotubesInference', 'results', 'myotubesInference_1','per_image');
rawImagesPath =  fullfile('..','raw images','tifs','rawMyotubesProjection');
segmentationMyofibresPath = fullfile('..','results','segmentedMyofibres');
skelMyofibresPath = fullfile('..','results','skeletonizedMyofibres');
segmentedNucleiPath = fullfile('..','results','segmentedNuclei_rz05');
extractedFeaturesPath = fullfile('..','results','extractedFeatures');

% Initialize image list and physical resolution settings
if ~exist(extractedFeaturesPath, 'dir'), mkdir(extractedFeaturesPath); end

listOfImageNames = dir(fullfile(inferredImagesPath, '*.tif'));
nOfImages = size(listOfImageNames,1);
imageResFactor = 0.2525251; % Pixel width calibration (um/pixel)

%% 2. Image Processing Loop
for nImg = 1:nOfImages
    imageName = listOfImageNames(nImg).name;
    rawImg = imread(fullfile(rawImagesPath, imageName));

    % Check if pre-processed masks already exist to save computation time
    if exist(fullfile(segmentationMyofibresPath, imageName),'file')
        BW_clean = imread(fullfile(segmentationMyofibresPath, imageName));
        BW_skel = imread(fullfile(skelMyofibresPath, imageName));
    else
        % Process raw inference masks if clean masks are missing
        minMyotubeLength = 600; % Threshold for filtering small artifacts (approx 150 um)
        
        % Convert probabilities to binary and apply morphological cleaning
        inferredSegmentationImg = uint8(imread(fullfile(inferredImagesPath, imageName))*255);
        BW_clean = segmentation_postprocessing(inferredSegmentationImg, minMyotubeLength);
        imwrite(BW_clean, fullfile(segmentationMyofibresPath, imageName));

        % Generate skeletonized representation of the fibres
        BW_skel = skeletonizeFibres(BW_clean, minMyotubeLength);
        imwrite(BW_skel, fullfile(skelMyofibresPath, imageName));
    end

    % Load and resize segmented nuclei masks to match raw image dimensions
    imNuclei = imread(fullfile(segmentedNucleiPath, imageName));
    imNuclei = imresize(imNuclei, size(rawImg), 'nearest');
    
    %% 3. Feature Extraction
    % Load cached features or calculate new morphological parameters
    if exist(fullfile(extractedFeaturesPath, strrep(imageName,'.tif','.mat')),'file')
        load(fullfile(extractedFeaturesPath, strrep(imageName,'.tif','.mat')))
        % Update skeleton length with calibrated units
        myotubesParams.totalSkelLength = sum(BW_skel(:) == 1) * imageResFactor;
        allImgsParams(nImg) = myotubesParams;
    else
        % Core analysis: calculate myofibre geometry and nuclei spatial distribution
        [myotubesParams, nucleiIng_filt, nucleiClusters] = myotubes_analysis(BW_clean, BW_skel, imNuclei, rawImg);
        
        myotubesParams.fileName = imageName;
        myotubesParams.totalSkelLength = sum(BW_skel(:) == 1) * imageResFactor;
        allImgsParams(nImg) = myotubesParams;
        
        % Archive results for reproducibility
        save(fullfile(extractedFeaturesPath, strrep(imageName,'.tif','.mat')), ...
            'myotubesParams', 'nucleiClusters', 'nucleiIng_filt')
    end

    disp([num2str(nImg) '/' num2str(nOfImages) ' processed: ' imageName])
end

%% 4. Data Conversion and Normalization
% Convert structure array to table for statistical export
T = struct2table(allImgsParams);

% Convert pixel-based lengths to um (totalSkelLength is already in um)
lengthVars = {'aveg_meanDiam','std_meanDiam','max_maxDiam','aveg_maxDiam','std_maxDiam', ...
    'aveg_stdDiam','std_stdDiam','avg_diamWholeCulture','std_diamWholeCulture', ...
    'medianSkelLength','meanSkelLength','stdSkelLength','maxSkelLength','meanRatioAreaLength'};
T{:, lengthVars} = T{:, lengthVars} .* imageResFactor;
T.areaImage = T.areaImage .* imageResFactor^2;   % pixels -> um^2
T.fusionIndex = 100 .* T.fusionIndex;            % fraction -> %

% Derived metric: myotube area (um^2) / total skeleton length (um)
T.overallRatioAreaLength = (T.percMyoArea ./ 100) .* T.areaImage ./ T.totalSkelLength;

% Rename features with descriptive names and units
% (diameters: 2 x distance from skeleton to myotube boundary;
%  myotube length: longest geodesic path of each skeleton component)
oldNames = {'fileName', ...
    'avg_diamWholeCulture','std_diamWholeCulture','max_maxDiam', ...
    'aveg_meanDiam','std_meanDiam','aveg_maxDiam','std_maxDiam','aveg_stdDiam','std_stdDiam', ...
    'nFibres','totalSkelLength','medianSkelLength','meanSkelLength','stdSkelLength','maxSkelLength', ...
    'totalBranches','meanBranches','percMyoArea','meanRatioAreaLength','overallRatioAreaLength', ...
    'fusionIndex','totalNuclei','nNucleiClusters','meanNucleiPerCluster', ...
    'meanMyoIntensity','areaImage'};
newNames = {'Image', ...
    'MeanDiameter_um','SDDiameter_um','MaxDiameter_um', ...
    'MeanOfMyotubeMeanDiameters_um','SDOfMyotubeMeanDiameters_um','MeanOfMyotubeMaxDiameters_um', ...
    'SDOfMyotubeMaxDiameters_um','MeanWithinMyotubeDiameterSD_um','SDOfWithinMyotubeDiameterSD_um', ...
    'NumberOfMyotubes','TotalSkeletonLength_um','MedianMyotubeLength_um','MeanMyotubeLength_um', ...
    'SDMyotubeLength_um','LongestMyotube_um', ...
    'TotalBranches','MeanBranchesPerMyotube','MyotubeCoverage_pct','MeanMyotubeAreaToLength_um', ...
    'MyotubeAreaToSkeletonLength_um', ...
    'FusionIndex_pct','TotalNuclei','NuclearClusters','MeanNucleiPerCluster', ...
    'MeanDesminIntensity_au','ImageArea_um2'};
T_res = renamevars(T(:, oldNames), oldNames, newNames);

%% 5. Export Results
% Save all features (whole-image values plus per-myotube summaries)
writetable(T_res, fullfile(extractedFeaturesPath, ['features_allMetrics_' date '.xlsx']))

% Save the whole-image metrics shown in Fig. 3 (E: MeanDiameter_um, F: MyotubeCoverage_pct,
% G: TotalSkeletonLength_um, H: TotalBranches, I: NuclearClusters, J: MeanNucleiPerCluster,
% K: FusionIndex_pct)
wholeImgVars = {'Image','MeanDiameter_um','SDDiameter_um','MaxDiameter_um', ...
    'MyotubeCoverage_pct','TotalSkeletonLength_um','LongestMyotube_um','TotalBranches', ...
    'MyotubeAreaToSkeletonLength_um','FusionIndex_pct','TotalNuclei','NuclearClusters', ...
    'MeanNucleiPerCluster','MeanDesminIntensity_au','ImageArea_um2'};
writetable(T_res(:, wholeImgVars), fullfile(extractedFeaturesPath, ['features_wholeImage_' date '.xlsx']))
